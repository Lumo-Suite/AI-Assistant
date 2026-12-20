package com.lumosuite.gmail_background;

import android.accounts.Account;
import com.google.android.gms.auth.api.identity.AuthorizationRequest;
import com.google.android.gms.auth.api.identity.Identity;
import com.google.android.gms.common.api.Scope;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;
import java.util.Collections;

// Workmanager engines have no activity. Never launch an interactive resolution here.
public final class GmailBackgroundPlugin implements FlutterPlugin {
    private MethodChannel channel;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        channel = new MethodChannel(binding.getBinaryMessenger(), "assistant/gmail-background");
        channel.setMethodCallHandler((call, result) -> {
            if (!"access".equals(call.method)) {
                result.notImplemented();
                return;
            }
            String address = call.arguments();
            if (address == null || address.trim().isEmpty()) {
                result.error("account", "Missing Gmail account", null);
                return;
            }
            String scope = "https://mail.google.com/";
            AuthorizationRequest request = AuthorizationRequest.builder()
                    .setAccount(new Account(address, "com.google"))
                    .setRequestedScopes(Collections.singletonList(new Scope(scope)))
                    .build();
            Identity.getAuthorizationClient(binding.getApplicationContext()).authorize(request)
                    .addOnSuccessListener(grant -> {
                        if (grant.hasResolution() || !grant.getGrantedScopes().contains(scope)
                                || grant.getAccessToken() == null) {
                            result.error("authorization", "Sign in again", null);
                        } else {
                            result.success(grant.getAccessToken());
                        }
                    })
                    .addOnFailureListener(error -> result.error("authorization", "Google unavailable", null));
        });
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
    }
}
