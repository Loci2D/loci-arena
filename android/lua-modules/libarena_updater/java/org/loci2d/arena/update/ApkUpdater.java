package org.loci2d.arena.update;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.SystemClock;
import android.util.Log;

import androidx.annotation.Keep;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.security.MessageDigest;

import javax.net.ssl.HttpsURLConnection;

@Keep // Called from the native Lua module.
public final class ApkUpdater {
    private static final String RELEASES = "https://github.com/Loci2D/loci-arena/releases/";
    private static final String MANIFEST = RELEASES + "latest/download/version.json";
    private static final int MAX_MANIFEST_BYTES = 16 * 1024;
    private static final long MAX_APK_BYTES = 256L * 1024 * 1024;
    private static final int TIMEOUT_MS = 12_000;
    private static final String LOG_TAG = "ArenaApkUpdater";
    private static volatile String status = "idle|";
    private static File readyApk;

    private ApkUpdater() {}

    public static String version(Activity activity) throws PackageManager.NameNotFoundException {
        return installedPackage(activity).versionName;
    }

    public static String poll(Activity activity) {
        return status;
    }

    public static synchronized String start(Activity activity) {
        if (status.startsWith("busy|")) {
            return status;
        }
        if (status.startsWith("ready|") && readyApk != null && readyApk.isFile()) {
            Intent intent = new Intent(activity, InstallActivity.class);
            status = "busy|Aguardando confirmação no Android...";
            activity.runOnUiThread(() -> {
                try {
                    activity.startActivity(intent);
                } catch (RuntimeException error) {
                    Log.w(LOG_TAG, "Could not open installer activity", error);
                    finishInstall("error|Não foi possível abrir o instalador.");
                }
            });
            return status;
        }
        status = "busy|Consultando a versão mais recente...";
        Context context = activity.getApplicationContext();
        new Thread(() -> downloadUpdate(context), "arena-apk-update").start();
        return status;
    }

    static synchronized File verifiedApk() {
        return readyApk;
    }

    static synchronized void finishInstall(String result) {
        if (readyApk != null) {
            readyApk.delete();
            readyApk = null;
        }
        status = result;
    }

    private static PackageInfo installedPackage(Context context)
            throws PackageManager.NameNotFoundException {
        return context.getPackageManager().getPackageInfo(context.getPackageName(), 0);
    }

    @SuppressWarnings("deprecation")
    private static long versionCode(PackageInfo info) {
        return Build.VERSION.SDK_INT >= 28 ? info.getLongVersionCode() : info.versionCode;
    }

    private static void downloadUpdate(Context context) {
        File file = null;
        boolean ready = false;
        String result = "error|Falha na atualização. Verifique a conexão e tente novamente.";
        try {
            JSONObject manifest = releaseManifest();
            long releaseCode = manifest.getLong("versionCode");
            String releaseName = manifest.getString("versionName");
            if (releaseCode <= 0 || !releaseName.matches("[0-9]+\\.[0-9]+\\.[0-9]+([-+][0-9A-Za-z.+-]+)?")) {
                throw new JSONException("Invalid release version");
            }
            if (releaseCode <= versionCode(installedPackage(context))) {
                result = "idle|O jogo já está atualizado.";
                return;
            }

            long size = manifest.getLong("size");
            String hash = manifest.getString("sha256");
            String apkUrl = manifest.getString("url");
            String expectedUrl = RELEASES + "download/v" + releaseName
                    + "/loci-arena-" + releaseName + "-release.apk";
            if (size <= 0 || size > MAX_APK_BYTES || !hash.matches("[a-fA-F0-9]{64}")
                    || !apkUrl.equals(expectedUrl)) {
                throw new JSONException("Invalid APK metadata");
            }

            File directory = new File(context.getCacheDir(), "arena-update");
            if (!directory.isDirectory() && !directory.mkdirs()) {
                throw new IOException("Could not create update cache");
            }
            file = new File(directory, "update.apk");
            downloadApk(apkUrl, file, releaseName, size, hash);

            PackageInfo downloaded = context.getPackageManager().getPackageArchiveInfo(file.getPath(), 0);
            if (downloaded == null || !context.getPackageName().equals(downloaded.packageName)
                    || versionCode(downloaded) != releaseCode || !releaseName.equals(downloaded.versionName)) {
                throw new IOException("Downloaded APK does not match release metadata");
            }

            synchronized (ApkUpdater.class) {
                readyApk = file;
                status = "ready|Versão " + releaseName + " pronta. Toque em Instalar.";
                ready = true;
            }
        } catch (Exception error) {
            Log.w(LOG_TAG, "APK update failed", error);
        } finally {
            if (!ready && file != null) {
                file.delete();
            }
            if (!ready) {
                status = result;
            }
        }
    }

    private static JSONObject releaseManifest() throws IOException, JSONException {
        HttpsURLConnection connection = connect(MANIFEST);
        long deadline = SystemClock.elapsedRealtime() + 30_000;
        try (InputStream input = connection.getInputStream();
             ByteArrayOutputStream bytes = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[4096];
            int count;
            while ((count = input.read(buffer)) != -1) {
                if (bytes.size() + count > MAX_MANIFEST_BYTES || SystemClock.elapsedRealtime() > deadline) {
                    throw new IOException("Invalid manifest response");
                }
                bytes.write(buffer, 0, count);
            }
            return new JSONObject(bytes.toString("UTF-8"));
        } finally {
            connection.disconnect();
        }
    }

    private static void downloadApk(String url, File file, String releaseName, long size, String hash)
            throws Exception {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        HttpsURLConnection connection = connect(url);
        long deadline = SystemClock.elapsedRealtime() + 300_000;
        status = "busy|Baixando v" + releaseName + "... 0%";
        try (InputStream input = connection.getInputStream();
             FileOutputStream output = new FileOutputStream(file)) {
            byte[] buffer = new byte[64 * 1024];
            long downloaded = 0;
            long progress = 0;
            int count;
            while ((count = input.read(buffer)) != -1) {
                downloaded += count;
                if (downloaded > size || SystemClock.elapsedRealtime() > deadline) {
                    throw new IOException("Unexpected download length or timeout");
                }
                digest.update(buffer, 0, count);
                output.write(buffer, 0, count);
                long percent = downloaded * 100 / size;
                if (percent != progress) {
                    status = "busy|Baixando v" + releaseName + "... " + percent + "%";
                    progress = percent;
                }
            }
            if (downloaded != size || !hash.equalsIgnoreCase(hex(digest.digest()))) {
                throw new IOException("APK size or checksum mismatch");
            }
        } finally {
            connection.disconnect();
        }
    }

    private static String hex(byte[] bytes) {
        StringBuilder result = new StringBuilder(bytes.length * 2);
        for (byte value : bytes) {
            result.append(Character.forDigit((value >> 4) & 15, 16));
            result.append(Character.forDigit(value & 15, 16));
        }
        return result.toString();
    }

    private static HttpsURLConnection connect(String address) throws IOException {
        URL url = new URL(address);
        for (int redirects = 0; redirects <= 5; redirects++) {
            String host = url.getHost();
            if (!"https".equals(url.getProtocol()) || url.getUserInfo() != null
                    || (url.getPort() != -1 && url.getPort() != 443)
                    || !(host.equals("github.com") || host.endsWith(".githubusercontent.com"))) {
                throw new IOException("Unexpected update host");
            }
            HttpsURLConnection connection = (HttpsURLConnection) url.openConnection();
            connection.setInstanceFollowRedirects(false);
            connection.setConnectTimeout(TIMEOUT_MS);
            connection.setReadTimeout(TIMEOUT_MS);
            connection.setRequestProperty("User-Agent", "LociArena-Android");
            try {
                int code = connection.getResponseCode();
                if (code == 200) {
                    return connection;
                }
                String location = connection.getHeaderField("Location");
                if (code < 300 || code >= 400 || location == null) {
                    throw new IOException("Unexpected update response: " + code);
                }
                url = new URL(url, location);
            } catch (IOException error) {
                connection.disconnect();
                throw error;
            }
            connection.disconnect();
        }
        throw new IOException("Too many update redirects");
    }
}
