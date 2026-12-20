import * as oauth from "oauth4webapi";

export const outlook = "Outlook / Microsoft 365";
export const outlookHost = "outlook.office365.com";
const base = "https://login.microsoftonline.com/common/oauth2/v2.0";
const authority = {
  issuer: "https://login.microsoftonline.com/common/v2.0",
  token_endpoint: base + "/token",
};
const scope = "offline_access https://outlook.office.com/IMAP.AccessAsUser.All";

function grant(result, previous) {
  const refresh = result.refresh_token ?? previous;
  if (
    !refresh ||
    !Number.isFinite(result.expires_in) ||
    result.expires_in <= 0 ||
    result.token_type !== "bearer"
  )
    throw Error("Microsoft 离线授权不完整");
  return {
    access: result.access_token,
    refresh,
    expires: Date.now() + result.expires_in * 1000,
  };
}

export async function beginMicrosoft(clientId, address, redirect) {
  if (!/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(clientId))
    throw Error("请填写 Microsoft 应用 ID");
  const client = { client_id: clientId };
  const state = oauth.generateRandomState();
  const verifier = oauth.generateRandomCodeVerifier();
  const params = new URLSearchParams({
    client_id: clientId,
    response_type: "code",
    redirect_uri: redirect,
    scope,
    state,
    login_hint: address,
    prompt: "select_account",
    code_challenge_method: "S256",
    code_challenge: await oauth.calculatePKCECodeChallenge(verifier),
  });
  return {
    url: base + "/authorize?" + params,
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
        oauth.None(),
        callback,
        redirect,
        verifier,
        { signal: AbortSignal.any([signal, AbortSignal.timeout(20000)]) },
      );
      return grant(
        await oauth.processAuthorizationCodeResponse(
          authority,
          client,
          response,
        ),
      );
    },
  };
}

export async function renewMicrosoft(clientId, refresh, signal) {
  const client = { client_id: clientId };
  const response = await oauth.refreshTokenGrantRequest(
    authority,
    client,
    oauth.None(),
    refresh,
    { signal: AbortSignal.any([signal, AbortSignal.timeout(20000)]) },
  );
  return grant(
    await oauth.processRefreshTokenResponse(authority, client, response),
    refresh,
  );
}
