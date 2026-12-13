package com.flyu518.openvpn;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.net.VpnService;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

public final class OpenVpnService extends VpnService {
    public static final String ACTION_CONNECT = "com.flyu518.openvpn.action.CONNECT";
    public static final String ACTION_DISCONNECT = "com.flyu518.openvpn.action.DISCONNECT";
    public static final String ACTION_STATUS = "com.flyu518.openvpn.action.STATUS";

    public static final String EXTRA_PROFILE = "profile";
    public static final String EXTRA_PROFILE_HASH = "profile_hash";
    public static final String EXTRA_USERNAME = "username";
    public static final String EXTRA_PASSWORD = "password";
    public static final String EXTRA_STATE = "state";
    public static final String EXTRA_MESSAGE = "message";
    public static final String EXTRA_BYTES_IN = "bytes_in";
    public static final String EXTRA_BYTES_OUT = "bytes_out";

    private static final String TAG = "OpenVPNAndroid";
    private static final String PREFS_NAME = "vpn";
    private static final String CHANNEL_ID = "openvpn_status";
    private static final int NOTIFICATION_ID = 1001;
    private static final int MAX_PROFILE_BYTES = 4 * 1024 * 1024;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final AtomicBoolean active = new AtomicBoolean(false);
    private final AtomicBoolean finishing = new AtomicBoolean(false);
    private volatile NativeEngine engine;
    private volatile String activeProfileHash = "";
    private volatile boolean foregroundStarted;

    private final Runnable pollRunnable = new Runnable() {
        @Override
        public void run() {
            if (!active.get()) return;
            final String hash = activeProfileHash;
            final NativeEngine current = engine;
            if (current == null || hash == null || hash.isEmpty()) {
                handler.postDelayed(this, 250);
                return;
            }
            final int state = current.state();
            final long[] stats = current.stats();
            final String message = messageFor(state, current.lastError());
            if (state == NativeEngine.STATE_FAILED ||
                state == NativeEngine.STATE_DISCONNECTED) {
                finishSession(hash, state, message, stats[0], stats[1]);
                return;
            }
            publish(hash, state, message, stats[0], stats[1], false);
            updateNotification(message);
            handler.postDelayed(this, 1000);
        }
    };

    @Override
    public void onCreate() {
        super.onCreate();
        createNotificationChannel();
        final String stored = prefs().getString("active_profile", "");
        if (stored != null && !stored.isEmpty()) activeProfileHash = stored;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent == null) {
            stopSelf();
            return START_NOT_STICKY;
        }
        final String action = intent.getAction();
        if (ACTION_DISCONNECT.equals(action)) {
            disconnectAndStop();
            return START_NOT_STICKY;
        }
        if (!ACTION_CONNECT.equals(action)) {
            stopSelf();
            return START_NOT_STICKY;
        }

        final String requestedHash = intent.getStringExtra(EXTRA_PROFILE_HASH);
        if (!active.compareAndSet(false, true)) {
            publishRejected(requestedHash, "已有 VPN 连接正在运行");
            return START_NOT_STICKY;
        }
        finishing.set(false);
        startForegroundCompat(buildNotification("正在连接…"));
        if (requestedHash == null || requestedHash.isEmpty()) {
            active.set(false);
            stopForegroundCompat();
            stopSelf();
            return START_NOT_STICKY;
        }

        activeProfileHash = requestedHash;
        final String profilePath = intent.getStringExtra(EXTRA_PROFILE);
        final String username = intent.getStringExtra(EXTRA_USERNAME);
        final String password = intent.getStringExtra(EXTRA_PASSWORD);
        intent.removeExtra(EXTRA_PASSWORD);
        publish(requestedHash, NativeEngine.STATE_CONNECTING,
            "正在连接…", 0, 0, false);
        executor.execute(() ->
            connectProfile(requestedHash, profilePath, username, password));
        handler.removeCallbacks(pollRunnable);
        handler.post(pollRunnable);
        return START_NOT_STICKY;
    }

    @Override
    public void onRevoke() {
        disconnectAndStop();
    }

    @Override
    public void onDestroy() {
        final String hash = activeProfileHash;
        final boolean wasActive = active.getAndSet(false);
        handler.removeCallbacksAndMessages(null);
        cleanupEngine();
        executor.shutdownNow();
        stopForegroundCompat();
        if (wasActive && hash != null && !hash.isEmpty()) {
            publish(hash, NativeEngine.STATE_DISCONNECTED,
                "已断开", 0, 0, true);
        }
        activeProfileHash = "";
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void connectProfile(String hash,
                                String profilePath,
                                String username,
                                String password) {
        try {
            final String profile = readProfile(profilePath);
            if (profile == null || profile.isEmpty()) {
                fail(hash, "配置文件为空或无法读取");
                return;
            }
            final NativeEngine created = new NativeEngine(new AndroidTunBridge(this));
            if (!active.get() || !hash.equals(activeProfileHash)) {
                created.close();
                return;
            }
            engine = created;
            if (!created.connect(profile, username, password)) {
                fail(hash, created.lastError().isEmpty()
                    ? "OpenVPN 无法启动"
                    : created.lastError());
            }
        } catch (Exception error) {
            fail(hash, error.getMessage() == null
                ? "OpenVPN 启动失败" : error.getMessage());
        }
    }

    private void fail(String hash, String message) {
        finishSession(hash, NativeEngine.STATE_FAILED, message, 0, 0);
    }

    private void finishSession(String hash,
                               int finalState,
                               String message,
                               long bytesIn,
                               long bytesOut) {
        if (!active.getAndSet(false)) return;
        if (!finishing.compareAndSet(false, true)) return;
        handler.removeCallbacks(pollRunnable);
        executor.execute(() -> {
            cleanupEngine();
            handler.post(() -> {
                publish(hash, finalState, message, bytesIn, bytesOut, true);
                activeProfileHash = "";
                stopForegroundCompat();
                stopSelf();
            });
        });
    }

    private void disconnectAndStop() {
        if (!active.get()) {
            String hash = activeProfileHash;
            if (hash == null || hash.isEmpty()) {
                final String stored = prefs().getString("active_profile", "");
                hash = stored == null ? "" : stored;
            }
            if (!hash.isEmpty()) {
                publish(hash, NativeEngine.STATE_DISCONNECTED,
                    "已断开", 0, 0, true);
            }
            activeProfileHash = "";
            stopForegroundCompat();
            stopSelf();
            return;
        }
        finishSession(activeProfileHash, NativeEngine.STATE_DISCONNECTED,
            "已断开", 0, 0);
    }

    private void cleanupEngine() {
        final NativeEngine current = engine;
        engine = null;
        if (current == null) return;
        try {
            current.disconnect();
        } catch (Exception error) {
            Log.w(TAG, "disconnect failed", error);
        } finally {
            try {
                current.close();
            } catch (Exception error) {
                Log.w(TAG, "close failed", error);
            }
        }
    }

    private String readProfile(String path) throws Exception {
        if (path == null) return null;
        final File file = new File(path).getCanonicalFile();
        final File root = getFilesDir().getCanonicalFile();
        final String rootPrefix = root.getCanonicalPath() + File.separator;
        if (!file.getCanonicalPath().startsWith(rootPrefix)) {
            throw new SecurityException("配置文件路径无效");
        }
        if (!file.isFile() || file.length() > MAX_PROFILE_BYTES) {
            throw new IllegalArgumentException("配置文件过大");
        }
        try (InputStream input = new FileInputStream(file);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            final byte[] buffer = new byte[8192];
            int total = 0;
            int count;
            while ((count = input.read(buffer)) != -1) {
                total += count;
                if (total > MAX_PROFILE_BYTES) {
                    throw new IllegalArgumentException("配置文件过大");
                }
                output.write(buffer, 0, count);
            }
            return output.toString("UTF-8");
        }
    }

    private String messageFor(int state, String error) {
        switch (state) {
            case NativeEngine.STATE_CONNECTING:
                return "正在连接…";
            case NativeEngine.STATE_CONNECTED:
                return "已连接";
            case NativeEngine.STATE_FAILED:
                return error == null || error.isEmpty() ? "连接失败" : error;
            case NativeEngine.STATE_DISCONNECTED:
                return "已断开";
            default:
                return "未连接";
        }
    }

    private void publish(String hash,
                         int state,
                         String message,
                         long bytesIn,
                         long bytesOut,
                         boolean clearActive) {
        final SharedPreferences.Editor editor = prefs().edit()
            .putInt(stateKey(hash), state)
            .putString(messageKey(hash), message)
            .putLong(bytesInKey(hash), bytesIn)
            .putLong(bytesOutKey(hash), bytesOut);
        if (clearActive) {
            editor.remove("active_profile");
        } else {
            editor.putString("active_profile", hash);
        }
        editor.apply();
        broadcastStatus(hash, state, message, bytesIn, bytesOut);
    }

    private void publishRejected(String hash, String message) {
        if (hash == null || hash.isEmpty()) return;
        prefs().edit()
            .putInt(stateKey(hash), NativeEngine.STATE_FAILED)
            .putString(messageKey(hash), message)
            .putLong(bytesInKey(hash), 0)
            .putLong(bytesOutKey(hash), 0)
            .apply();
        broadcastStatus(hash, NativeEngine.STATE_FAILED, message, 0, 0);
    }

    private void broadcastStatus(String hash,
                                 int state,
                                 String message,
                                 long bytesIn,
                                 long bytesOut) {
        final Intent status = new Intent(ACTION_STATUS)
            .setPackage(getPackageName())
            .putExtra(EXTRA_PROFILE_HASH, hash)
            .putExtra(EXTRA_STATE, state)
            .putExtra(EXTRA_MESSAGE, message)
            .putExtra(EXTRA_BYTES_IN, bytesIn)
            .putExtra(EXTRA_BYTES_OUT, bytesOut);
        sendBroadcast(status);
    }

    private SharedPreferences prefs() {
        return getSharedPreferences(PREFS_NAME, MODE_PRIVATE);
    }

    private String stateKey(String hash) {
        return "state_" + hash;
    }

    private String messageKey(String hash) {
        return "message_" + hash;
    }

    private String bytesInKey(String hash) {
        return "bytes_in_" + hash;
    }

    private String bytesOutKey(String hash) {
        return "bytes_out_" + hash;
    }

    private void createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        final NotificationChannel channel = new NotificationChannel(
            CHANNEL_ID, "VPN 状态", NotificationManager.IMPORTANCE_LOW);
        channel.setDescription("显示当前 VPN 连接状态");
        getSystemService(NotificationManager.class).createNotificationChannel(channel);
    }

    private Notification buildNotification(String text) {
        final PendingIntent openApp = PendingIntent.getActivity(
            this,
            1,
            new Intent(this, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        final PendingIntent disconnect = PendingIntent.getService(
            this,
            2,
            new Intent(this, OpenVpnService.class).setAction(ACTION_DISCONNECT),
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        final Notification.Builder builder =
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, CHANNEL_ID)
                : new Notification.Builder(this);
        return builder
            .setSmallIcon(R.drawable.ic_stat_vpn)
            .setContentTitle("OpenVPN")
            .setContentText(text)
            .setContentIntent(openApp)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "断开", disconnect)
            .build();
    }

    private void updateNotification(String text) {
        if (!foregroundStarted) return;
        getSystemService(NotificationManager.class)
            .notify(NOTIFICATION_ID, buildNotification(text));
    }

    private void startForegroundCompat(Notification notification) {
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION_ID, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
        } else {
            startForeground(NOTIFICATION_ID, notification);
        }
        foregroundStarted = true;
    }

    private void stopForegroundCompat() {
        if (!foregroundStarted) return;
        foregroundStarted = false;
        stopForeground(STOP_FOREGROUND_REMOVE);
    }
}
