import * as oauth from "oauth4webapi";

export const outlook = "Outlook / Microsoft 365";
export const outlookHost = "outlook.office365.com";
const base = "https://login.microsoftonline.com/common/oauth2/v2.0";
const microsoft = {
  issuer: "https://login.microsoftonline.com/common/v2.0",
  token_endpoint: base + "/token",
  authorization_endpoint: base + "/authorize",
};
const google = {
  issuer: "https://accounts.google.com",
  token_endpoint: "https://oauth2.googleapis.com/token",
  authorization_endpoint: "https://accounts.google.com/o/oauth2/v2/auth",
};

function config({ provider, clientId }, clientSecret) {
  const client = { client_id: clientId };
  if (
    provider === "Gmail" &&
    /^\d+(?:-[\w-]+)?\.apps\.googleusercontent\.com$/.test(clientId) &&
    clientSecret
  )
    return {
      authority: google,
      client,
      auth: oauth.ClientSecretPost(clientSecret),
    };
  if (
    provider === outlook &&
    /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(clientId)
  )
    return { authority: microsoft, client, auth: oauth.None() };
  throw Error("请核对邮件应用配置");
}

function grant(result, previous) {
  const refresh = result.refresh_token ?? previous;
  if (
    !refresh ||
    !Number.isFinite(result.expires_in) ||
    result.expires_in <= 0 ||
    result.token_type !== "bearer"
  )
    throw Error("邮箱离线授权不完整");
  return {
    access: result.access_token,
    refresh,
    expires: Date.now() + result.expires_in * 1000,
  };
}

export async function beginMailLogin(account, redirect, clientSecret) {
  const { authority, client, auth } = config(account, clientSecret);
  const state = oauth.generateRandomState();
  const verifier = oauth.generateRandomCodeVerifier();
  const params = new URLSearchParams({
    client_id: account.clientId,
    response_type: "code",
    redirect_uri: redirect,
    ...(authority === google
      ? {
          scope: "https://mail.google.com/",
          access_type: "offline",
          prompt: "consent select_account",
        }
      : {
          scope:
            "offline_access https://outlook.office.com/IMAP.AccessAsUser.All",
          prompt: "select_account",
        }),
    state,
    login_hint: account.address,
    code_challenge_method: "S256",
    code_challenge: await oauth.calculatePKCECodeChallenge(verifier),
  });
  return {
    url: authority.authorization_endpoint + "?" + params,
    state,
    async exchange(query, signal) {
      const callback = oauth.validateAuthResponse(
        authority,
        client,
        query,
        state,
      );
      const response = await oauth.authorizationCodeGrantRequest(
        authority,
        client,
        auth,
        callback,
        redirect,
        verifier,
        { signal: AbortSignal.any([signal, AbortSignal.timeout(20000)]) },
      );
      const result = grant(
        await oauth.processAuthorizationCodeResponse(
          authority,
          client,
          response,
        ),
      );
      if (authority === google) result.clientSecret = clientSecret;
      return result;
    },
  };
}

export async function renewMailLogin(
  account,
  { refresh, clientSecret },
  signal,
) {
  const { authority, client, auth } = config(account, clientSecret);
  const response = await oauth.refreshTokenGrantRequest(
    authority,
    client,
    auth,
    refresh,
    { signal: AbortSignal.any([signal, AbortSignal.timeout(20000)]) },
  );
  const result = grant(
    await oauth.processRefreshTokenResponse(authority, client, response),
    refresh,
  );
  if (authority === google) result.clientSecret = clientSecret;
  return result;
}
