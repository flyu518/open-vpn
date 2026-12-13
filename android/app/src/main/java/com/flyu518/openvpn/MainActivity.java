package com.flyu518.openvpn;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.net.VpnService;
import android.os.Build;
import android.os.Bundle;
import android.provider.OpenableColumns;
import android.text.InputType;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public final class MainActivity extends Activity {
    private static final int REQUEST_OPEN_PROFILE = 100;
    private static final int REQUEST_VPN_CONSENT = 101;
    private static final int REQUEST_NOTIFICATIONS = 102;
    private static final int MAX_PROFILE_BYTES = 4 * 1024 * 1024;
    private static final Pattern REMOTE_PATTERN = Pattern.compile(
        "(?im)^\\s*remote\\s+(\\S+)\\s+(\\d+)");
    private static final Pattern EXTERNAL_PKI_PATTERN = Pattern.compile(
        "(?im)^\\s*(?:ca|cert|key|pkcs12|tls-auth|tls-crypt)\\s+(?!<)(\\S+)");

    private TextView statusView;
    private TextView statsView;
    private TextView profileNameView;
    private TextView profileMetaView;
    private Button connectButton;
    private File profileFile;
    private String pendingUsername;
    private String pendingPassword;
    private boolean receiverRegistered;

    private final BroadcastReceiver statusReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            applyStatus(
                intent.getIntExtra(OpenVpnService.EXTRA_STATE, NativeEngine.STATE_IDLE),
                intent.getStringExtra(OpenVpnService.EXTRA_MESSAGE),
                intent.getLongExtra(OpenVpnService.EXTRA_BYTES_IN, 0),
                intent.getLongExtra(OpenVpnService.EXTRA_BYTES_OUT, 0));
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        statusView = findViewById(R.id.status);
        statsView = findViewById(R.id.stats);
        profileNameView = findViewById(R.id.profileName);
        profileMetaView = findViewById(R.id.profileMeta);
        connectButton = findViewById(R.id.connectButton);
        final Button importButton = findViewById(R.id.importButton);

        importButton.setOnClickListener(view -> openProfilePicker());
        connectButton.setOnClickListener(view -> {
            final int state = prefs().getInt("state", NativeEngine.STATE_IDLE);
            if (state == NativeEngine.STATE_CONNECTING ||
                state == NativeEngine.STATE_CONNECTED) {
                stopVpn();
            } else {
                showCredentialsDialog();
            }
        });

        profileFile = new File(getFilesDir(), "current.ovpn");
        loadProfile();
        registerStatusReceiver();
        requestNotificationPermission();
    }

    @Override
    protected void onResume() {
        super.onResume();
        applyStoredStatus();
        loadProfile();
    }

    @Override
    protected void onDestroy() {
        if (receiverRegistered) {
            unregisterReceiver(statusReceiver);
            receiverRegistered = false;
        }
        pendingPassword = null;
        super.onDestroy();
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQUEST_OPEN_PROFILE &&
            resultCode == RESULT_OK && data != null && data.getData() != null) {
            importProfile(data.getData());
        } else if (requestCode == REQUEST_VPN_CONSENT) {
            if (resultCode == RESULT_OK) {
                startVpn();
            } else {
                pendingUsername = null;
                pendingPassword = null;
                Toast.makeText(this, "未授权系统 VPN", Toast.LENGTH_LONG).show();
            }
        }
    }

    @Override
    public void onRequestPermissionsResult(int requestCode,
                                           String[] permissions,
                                           int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
    }

    private SharedPreferences prefs() {
        return getSharedPreferences("vpn", MODE_PRIVATE);
    }

    private void registerStatusReceiver() {
        final IntentFilter filter = new IntentFilter(OpenVpnService.ACTION_STATUS);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(statusReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(statusReceiver, filter);
        }
        receiverRegistered = true;
    }

    private void requestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED) {
            requestPermissions(
                new String[] {Manifest.permission.POST_NOTIFICATIONS},
                REQUEST_NOTIFICATIONS);
        }
    }

    private void openProfilePicker() {
        final Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*");
        startActivityForResult(intent, REQUEST_OPEN_PROFILE);
    }

    private void importProfile(Uri uri) {
        try {
            final byte[] content = readUri(uri);
            final String text = new String(content, "UTF-8");
            if (!REMOTE_PATTERN.matcher(text).find()) {
                throw new IllegalArgumentException("文件中没有找到 remote 服务器配置");
            }
            if (EXTERNAL_PKI_PATTERN.matcher(text).find()) {
                throw new IllegalArgumentException(
                    "请先将 ca/cert/key 等证书文件内联到配置中");
            }
            final File temp = new File(getFilesDir(), "current.ovpn.tmp");
            try (FileOutputStream output = new FileOutputStream(temp)) {
                output.write(content);
                output.getFD().sync();
            }
            if (profileFile.exists() && !profileFile.delete()) {
                throw new IllegalStateException("无法替换旧配置");
            }
            if (!temp.renameTo(profileFile)) {
                throw new IllegalStateException("无法保存配置文件");
            }
            final String displayName = displayName(uri);
            prefs().edit()
                .putString("profile_name", displayName)
                .putInt("state", NativeEngine.STATE_IDLE)
                .putString("message", "尚未连接")
                .apply();
            loadProfile();
            applyStoredStatus();
            Toast.makeText(this, "配置已导入", Toast.LENGTH_SHORT).show();
        } catch (Exception error) {
            Toast.makeText(this,
                error.getMessage() == null ? "配置导入失败" : error.getMessage(),
                Toast.LENGTH_LONG).show();
        }
    }

    private byte[] readUri(Uri uri) throws Exception {
        try (InputStream input = getContentResolver().openInputStream(uri);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            if (input == null) throw new IllegalArgumentException("无法读取文件");
            final byte[] buffer = new byte[8192];
            int total = 0;
            int count;
            while ((count = input.read(buffer)) != -1) {
                total += count;
                if (total > MAX_PROFILE_BYTES) {
                    throw new IllegalArgumentException("配置文件不能超过 4 MB");
                }
                output.write(buffer, 0, count);
            }
            return output.toByteArray();
        }
    }

    private String displayName(Uri uri) {
        try (Cursor cursor = getContentResolver().query(
            uri, new String[] {OpenableColumns.DISPLAY_NAME},
            null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                final int index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                if (index >= 0) {
                    final String name = cursor.getString(index);
                    if (name != null && !name.isEmpty()) return name;
                }
            }
        } catch (Exception ignored) {
        }
        return "OpenVPN 配置";
    }

    private void loadProfile() {
        if (profileFile == null || !profileFile.isFile()) {
            profileNameView.setText("尚未导入配置");
            profileMetaView.setText("支持 .ovpn / .conf，单个配置最大 4 MB");
            return;
        }
        final String name = prefs().getString("profile_name", profileFile.getName());
        profileNameView.setText(name == null ? profileFile.getName() : name);
        try (InputStream input = new java.io.FileInputStream(profileFile);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            final byte[] buffer = new byte[8192];
            int count;
            int total = 0;
            while ((count = input.read(buffer)) != -1 && total < 256 * 1024) {
                output.write(buffer, 0, count);
                total += count;
            }
            final String text = output.toString("UTF-8");
            final Matcher matcher = REMOTE_PATTERN.matcher(text);
            if (matcher.find()) {
                profileMetaView.setText("服务器 " + matcher.group(1) + ":" + matcher.group(2));
            } else {
                profileMetaView.setText("本地配置 · " + profileFile.length() + " 字节");
            }
        } catch (Exception error) {
            profileMetaView.setText("配置读取失败");
        }
    }

    private void showCredentialsDialog() {
        if (profileFile == null || !profileFile.isFile()) {
            Toast.makeText(this, "请先导入 .ovpn 配置", Toast.LENGTH_LONG).show();
            return;
        }
        final LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        final int padding = dp(20);
        layout.setPadding(padding, dp(8), padding, 0);

        final TextView userLabel = new TextView(this);
        userLabel.setText("用户名");
        layout.addView(userLabel);
        final EditText username = new EditText(this);
        username.setSingleLine(true);
        username.setText(prefs().getString("last_username", ""));
        layout.addView(username);

        final TextView passwordLabel = new TextView(this);
        passwordLabel.setText("密码");
        passwordLabel.setPadding(0, dp(12), 0, 0);
        layout.addView(passwordLabel);
        final EditText password = new EditText(this);
        password.setSingleLine(true);
        password.setInputType(InputType.TYPE_CLASS_TEXT |
            InputType.TYPE_TEXT_VARIATION_PASSWORD);
        layout.addView(password);

        final TextView note = new TextView(this);
        note.setText("仅证书认证的配置可以留空。密码不会保存到本地。");
        note.setTextSize(12);
        note.setPadding(0, dp(12), 0, 0);
        layout.addView(note);

        new AlertDialog.Builder(this)
            .setTitle("VPN 登录")
            .setView(layout)
            .setNegativeButton("取消", null)
            .setPositiveButton("连接", (dialog, which) -> {
                pendingUsername = username.getText().toString();
                pendingPassword = password.getText().toString();
                prefs().edit().putString("last_username", pendingUsername).apply();
                ensureVpnPermission();
            })
            .show();
    }

    private void ensureVpnPermission() {
        final Intent prepare = VpnService.prepare(this);
        if (prepare != null) {
            startActivityForResult(prepare, REQUEST_VPN_CONSENT);
        } else {
            startVpn();
        }
    }

    private void startVpn() {
        if (profileFile == null || !profileFile.isFile()) {
            Toast.makeText(this, "请先导入 .ovpn 配置", Toast.LENGTH_LONG).show();
            return;
        }
        final Intent intent = new Intent(this, OpenVpnService.class)
            .setAction(OpenVpnService.ACTION_CONNECT)
            .putExtra(OpenVpnService.EXTRA_PROFILE, profileFile.getAbsolutePath())
            .putExtra(OpenVpnService.EXTRA_USERNAME,
                pendingUsername == null ? "" : pendingUsername)
            .putExtra(OpenVpnService.EXTRA_PASSWORD,
                pendingPassword == null ? "" : pendingPassword);
        pendingUsername = null;
        pendingPassword = null;
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(intent);
            } else {
                startService(intent);
            }
        } catch (Exception error) {
            Toast.makeText(this,
                error.getMessage() == null ? "无法启动 VPN 服务" : error.getMessage(),
                Toast.LENGTH_LONG).show();
        }
    }

    private void stopVpn() {
        final Intent intent = new Intent(this, OpenVpnService.class)
            .setAction(OpenVpnService.ACTION_DISCONNECT);
        try {
            startService(intent);
        } catch (Exception error) {
            Toast.makeText(this, "无法发送断开请求", Toast.LENGTH_LONG).show();
        }
    }

    private void applyStoredStatus() {
        applyStatus(
            prefs().getInt("state", NativeEngine.STATE_IDLE),
            prefs().getString("message", "尚未连接"),
            prefs().getLong("bytes_in", 0),
            prefs().getLong("bytes_out", 0));
    }

    private void applyStatus(int state, String message, long bytesIn, long bytesOut) {
        final String text;
        switch (state) {
            case NativeEngine.STATE_CONNECTING:
                text = "正在连接";
                break;
            case NativeEngine.STATE_CONNECTED:
                text = "已连接";
                break;
            case NativeEngine.STATE_FAILED:
                text = "连接失败";
                break;
            case NativeEngine.STATE_DISCONNECTED:
                text = "已断开";
                break;
            default:
                text = "未连接";
                break;
        }
        final boolean busy = state == NativeEngine.STATE_CONNECTING ||
            state == NativeEngine.STATE_CONNECTED;
        connectButton.setText(busy ? "断开" : "连接");
        statusView.setText(text + (message == null || message.isEmpty()
            ? "" : "\n" + message));
        statsView.setText(formatBytes(bytesIn) + " ↓  /  " + formatBytes(bytesOut) + " ↑");
    }

    private String formatBytes(long bytes) {
        if (bytes < 1024) return bytes + " B";
        if (bytes < 1024 * 1024) return String.format(java.util.Locale.US, "%.1f KB", bytes / 1024.0);
        if (bytes < 1024L * 1024 * 1024) {
            return String.format(java.util.Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0));
        }
        return String.format(java.util.Locale.US, "%.1f GB", bytes / (1024.0 * 1024.0 * 1024.0));
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
