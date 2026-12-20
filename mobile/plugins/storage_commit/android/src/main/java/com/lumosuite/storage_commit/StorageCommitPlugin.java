package com.lumosuite.storage_commit;

import android.content.Context;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import java.util.UUID;

public final class StorageCommitPlugin implements FlutterPlugin {
    private MethodChannel channel;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        BinaryMessenger messenger = binding.getBinaryMessenger();
        Context context = binding.getApplicationContext();
        channel = new MethodChannel(messenger, "assistant/storage_commit",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue());
        channel.setMethodCallHandler((call, result) -> {
            if (!"flush".equals(call.method)) {
                result.notImplemented();
                return;
            }
            // flutter_secure_storage 11.2.0 uses apply() on these default stores.
            // A changed, non-secret marker makes commit() wait for a disk write.
            try {
                result.success(commit(context, "FlutterSecureKeyStorage")
                    && commit(context, "FlutterSecureStorage"));
            } catch (RuntimeException error) {
                result.success(false);
            }
        });
    }

    private static boolean commit(Context context, String store) {
        return context.getSharedPreferences(store, Context.MODE_PRIVATE).edit()
            .putString("assistant.commit", UUID.randomUUID().toString()).commit();
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
    }
}
