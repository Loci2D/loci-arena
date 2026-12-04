package org.loci2d.arena.update;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.util.Log;

import androidx.core.content.FileProvider;

import java.io.File;

/** Keeps permission and installer results out of the LÖVE game's Activity. */
public final class InstallActivity extends Activity {
    public static final class ApkProvider extends FileProvider {}

    private static final int ALLOW_INSTALL = 1;
    private static final int INSTALL_APK = 2;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (state == null) {
            openInstaller(true);
        }
    }

    @SuppressWarnings("deprecation") // The installer returns a result with EXTRA_RETURN_RESULT.
    private void openInstaller(boolean askPermission) {
        File apk = ApkUpdater.verifiedApk();
        if (apk == null || !apk.isFile()) {
            complete("error|APK indisponível. Baixe a atualização novamente.");
            return;
        }
        try {
            if (Build.VERSION.SDK_INT >= 26 && !getPackageManager().canRequestPackageInstalls()) {
                if (askPermission) {
                    Intent settings = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:" + getPackageName()));
                    startActivityForResult(settings, ALLOW_INSTALL);
                } else {
                    complete("error|Permissão de instalação não concedida.");
                }
                return;
            }

            Uri uri = FileProvider.getUriForFile(this, getPackageName() + ".apk-update", apk);
            Intent install = new Intent(Intent.ACTION_INSTALL_PACKAGE, uri);
            install.putExtra(Intent.EXTRA_RETURN_RESULT, true);
            install.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            startActivityForResult(install, INSTALL_APK);
        } catch (RuntimeException error) {
            Log.w("ArenaApkUpdater", "Could not open Android installer", error);
            complete("error|Não foi possível abrir o instalador.");
        }
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == ALLOW_INSTALL) {
            openInstaller(false);
        } else if (request == INSTALL_APK) {
            if (result == RESULT_OK) {
                complete("idle|Atualização instalada.");
            } else {
                complete("error|Instalação cancelada ou não concluída.");
            }
        }
    }

    private void complete(String result) {
        ApkUpdater.finishInstall(result);
        finish();
    }
}
