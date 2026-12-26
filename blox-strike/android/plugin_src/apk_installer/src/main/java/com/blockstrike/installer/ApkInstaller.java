package com.blockstrike.installer;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.util.Log;

import androidx.core.content.FileProvider;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

import java.io.File;

/**
 * Opens the system package installer for a downloaded APK.
 * Android still shows its own "Install" confirmation; the user taps once.
 */
public class ApkInstaller extends GodotPlugin {
    private static final String TAG = "ApkInstaller";

    public ApkInstaller(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return "ApkInstaller";
    }

    @UsedByGodot
    public boolean installApk(String absolutePath) {
        final Activity activity = getActivity();
        if (activity == null) {
            Log.e(TAG, "No activity");
            return false;
        }
        final File apk = new File(absolutePath);
        if (!apk.exists()) {
            Log.e(TAG, "APK not found: " + absolutePath);
            return false;
        }
        runOnUiThread(() -> {
            try {
                Uri uri = FileProvider.getUriForFile(
                        activity, activity.getPackageName() + ".apkinstaller", apk);
                Intent intent = new Intent(Intent.ACTION_VIEW);
                intent.setDataAndType(uri, "application/vnd.android.package-archive");
                intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION
                        | Intent.FLAG_ACTIVITY_NEW_TASK);
                activity.startActivity(intent);
            } catch (Exception e) {
                Log.e(TAG, "Install failed", e);
            }
        });
        return true;
    }
}
