package com.flyu518.openvpn;

import android.Manifest;
import android.app.Activity;
import android.app.Dialog;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.database.Cursor;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.net.Uri;
import android.net.VpnService;
import android.os.Build;
import android.os.Bundle;
import android.provider.OpenableColumns;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.util.Log;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public final class MainActivity extends Activity {
    private static final String TAG = "MainActivity";
    private static final int REQUEST_OPEN_PROFILE = 100;
    private static final int REQUEST_VPN_CONSENT = 101;
    private static final int REQUEST_NOTIFICATIONS = 102;
    private static final int REQUEST_EXPORT_PROFILE = 103;
    private static final int MAX_PROFILE_BYTES = 4 * 1024 * 1024;
    private static final Pattern REMOTE_PATTERN = Pattern.compile(
        "(?im)^\\s*remote\\s+(\\S+)\\s+(\\d+)");
    private static final Pattern EXTERNAL_PKI_PATTERN = Pattern.compile(
        "(?im)^\\s*(?:ca|cert|key|pkcs12|tls-auth|tls-crypt)\\s+(?!<)(\\S+)");
    private static final Pattern AUTH_USER_PASS_PATTERN = Pattern.compile(
        "(?im)^\\s*auth-user-pass(?:\\s|$)");
    private static final Pattern PROFILE_USERNAME_PATTERN = Pattern.compile(
        "(?im)^\\s*#\\s*OVPN_ACCESS_SERVER_USERNAME\\s*=\\s*([^\\r\\n#]+?)\\s*$");
    private static final Pattern AUTH_USER_PASS_BLOCK_PATTERN = Pattern.compile(
        "(?is)<auth-user-pass\\s*>([\\s\\S]*?)</auth-user-pass\\s*>");
    private static final Pattern AUTH_FAILURE_PATTERN = Pattern.compile(
        "auth_failed|authentication failed|login failed|invalid credentials|" +
            "invalid (?:username|password)|认证失败|用户名或密码(?:错误|不正确)|没有对应凭据",
        Pattern.CASE_INSENSITIVE);
    private static final Pattern AUTH_FAILURE_READABLE_PATTERN = Pattern.compile(
        "AUTH_FAILED|authentication failed|login failed|invalid (?:username|password)|" +
            "invalid credentials|认证失败|用户名或密码(?:错误|不正确)",
        Pattern.CASE_INSENSITIVE);
    private static final Pattern TIMEOUT_PATTERN = Pattern.compile(
        "timed?\\s*out|timeout", Pattern.CASE_INSENSITIVE);
    private static final Pattern UNREACHABLE_PATTERN = Pattern.compile(
        "connection refused|host not found|network.*unreachable|" +
            "no route to host", Pattern.CASE_INSENSITIVE);

    private LinearLayout profileList;
    private View profileEmptyView;
    private TextView profileCountView;
    private File profilesDir;
    private CredentialStore credentialStore;
    private String pendingUsername;
    private String pendingPassword;
    private String pendingProfileHash;
    private boolean pendingRememberCredentials;
    private boolean receiverRegistered;
    private boolean resumed;
    private String authPromptedHash;
    private String deferredAuthProfileHash;
    private String deferredAuthUsername;
    private Dialog detailDialog;
    private String detailDialogHash;
    private TextView detailNameView;
    private TextView detailStateView;
    private LinearLayout detailRowsView;
    private Button detailForgetView;
    private Button detailDeleteView;
    private TrafficChartView detailTrafficChart;
    private String pendingExportHash;
    private final Map<String, TrafficHistory> trafficHistories = new HashMap<>();
    private ExecutorService updateExecutor;
    private Dialog aboutDialog;
    private TextView aboutVersionView;
    private TextView aboutUpdateMessageView;
    private Button aboutCheckUpdateView;
    private Button aboutUpdateActionView;
    private UpdateChecker.Result updateResult = UpdateChecker.Result.idle();
    private boolean updateCheckRunning;
    private boolean activityDestroyed;

    private final BroadcastReceiver statusReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            final String hash = intent.getStringExtra(
                OpenVpnService.EXTRA_PROFILE_HASH);
            if (hash == null || hash.isEmpty()) {
                loadProfiles();
                return;
            }
            handleServiceStatus(
                hash,
                intent.getIntExtra(OpenVpnService.EXTRA_STATE,
                    NativeEngine.STATE_IDLE),
                intent.getStringExtra(OpenVpnService.EXTRA_MESSAGE),
                intent.getLongExtra(OpenVpnService.EXTRA_BYTES_IN, 0),
                intent.getLongExtra(OpenVpnService.EXTRA_BYTES_OUT, 0));
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        profileList = findViewById(R.id.profileList);
        profileEmptyView = findViewById(R.id.profileEmpty);
        profileCountView = findViewById(R.id.profileCount);
        final ImageButton importButton = findViewById(R.id.importButton);
        importButton.setOnClickListener(view -> openProfilePicker());
        final ImageButton aboutButton = findViewById(R.id.aboutButton);
        aboutButton.setOnClickListener(view -> showAboutDialog());

        profilesDir = new File(getFilesDir(), "profiles");
        credentialStore = new CredentialStore(this);
        updateExecutor = Executors.newSingleThreadExecutor();
        loadProfiles();
        registerStatusReceiver();
        requestNotificationPermission();
    }

    @Override
    protected void onResume() {
        super.onResume();
        resumed = true;
        loadProfiles();
        promptDeferredCredentials();
    }

    @Override
    protected void onPause() {
        resumed = false;
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        activityDestroyed = true;
        if (receiverRegistered) {
            unregisterReceiver(statusReceiver);
            receiverRegistered = false;
        }
        if (detailDialog != null) {
            detailDialog.dismiss();
            detailDialog = null;
        }
        if (aboutDialog != null) {
            aboutDialog.dismiss();
            aboutDialog = null;
        }
        if (updateExecutor != null) {
            updateExecutor.shutdownNow();
            updateExecutor = null;
        }
        clearPendingCredentials();
        deferredAuthProfileHash = null;
        deferredAuthUsername = null;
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
                final String hash = pendingProfileHash;
                clearPendingCredentials();
                if (hash != null) resetProfileState(
                    hash, NativeEngine.STATE_IDLE, getString(R.string.not_connected));
                refreshProfileRows();
                Toast.makeText(this, "未授权系统 VPN", Toast.LENGTH_LONG).show();
            }
        } else if (requestCode == REQUEST_EXPORT_PROFILE) {
            final String hash = pendingExportHash;
            pendingExportHash = null;
            if (resultCode == RESULT_OK && data != null &&
                data.getData() != null && hash != null) {
                exportProfile(hash, data.getData());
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

            ensureProfilesDir();
            final String hash = sha256(content);
            final File target = new File(profilesDir, hash + ".ovpn");
            final boolean existed = target.isFile();
            final File temp = new File(profilesDir, hash + ".ovpn.tmp");
            writeFile(temp, content);
            if (target.exists() && !target.delete()) {
                throw new IllegalStateException("无法替换旧配置");
            }
            if (!temp.renameTo(target)) {
                throw new IllegalStateException("无法保存配置文件");
            }

            final SharedPreferences.Editor editor = prefs().edit()
                .putString(profileNameKey(hash), displayName(uri));
            if (!prefs().contains(stateKey(hash))) {
                editor.putInt(stateKey(hash), NativeEngine.STATE_IDLE)
                    .putString(messageKey(hash), getString(R.string.not_connected));
            }
            editor.apply();
            loadProfiles();
            Toast.makeText(this,
                existed ? "配置已更新" : "配置已导入",
                Toast.LENGTH_SHORT).show();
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

    private void ensureProfilesDir() {
        if (!profilesDir.isDirectory() &&
            !profilesDir.mkdirs() &&
            !profilesDir.isDirectory()) {
            throw new IllegalStateException("无法创建配置目录");
        }
    }

    private void migrateLegacyProfile() throws Exception {
        final File legacy = new File(getFilesDir(), "current.ovpn");
        if (!legacy.isFile()) return;
        ensureProfilesDir();
        final byte[] content = readFileBytes(legacy, MAX_PROFILE_BYTES);
        final String hash = sha256(content);
        final File target = new File(profilesDir, hash + ".ovpn");
        if (!target.isFile()) {
            writeFile(target, content);
        }
        final String name = prefs().getString("profile_name", "OpenVPN 配置");
        final SharedPreferences.Editor editor = prefs().edit()
            .putString(profileNameKey(hash), name)
            .remove("profile_name");
        copyLegacyStatus(editor, hash);
        editor.apply();
        legacy.delete();
    }

    private void migrateLegacyPreferences() {
        final String selected = prefs().getString("selected_profile", "");
        if (selected != null && !selected.isEmpty() &&
            !prefs().contains(stateKey(selected))) {
            final SharedPreferences.Editor editor = prefs().edit();
            copyLegacyStatus(editor, selected);
            editor.apply();
        }

        if (prefs().getBoolean("credentials_encrypted_v2", false)) return;
        final String lastUsername = prefs().getString("last_username", "");
        final SharedPreferences.Editor editor = prefs().edit()
            .remove("last_username")
            .remove("selected_profile");
        for (File file : listProfiles()) {
            final String hash = profileHash(file);
            String username = prefs().getString("profile_username_" + hash, "");
            if ((username == null || username.isEmpty()) &&
                selected != null && selected.equals(hash)) {
                username = lastUsername;
            }
            migrateLegacyUsername(hash, username);
            editor.remove("profile_username_" + hash);
        }
        editor.putBoolean("credentials_encrypted_v2", true).apply();
    }

    private void migrateLegacyUsername(String hash, String username) {
        if (username == null || username.isEmpty()) return;
        final CredentialStore.Credentials saved = credentialStore.load(hash);
        if (saved != null &&
            (!saved.username.isEmpty() || !saved.password.isEmpty())) {
            return;
        }
        try {
            credentialStore.save(hash, username, "");
        } catch (Exception error) {
            Log.w(TAG, "Unable to migrate legacy username", error);
        }
    }

    private void copyLegacyStatus(SharedPreferences.Editor editor, String hash) {
        final int state = prefs().getInt("state", NativeEngine.STATE_IDLE);
        final String message = prefs().getString(
            "message", getString(R.string.not_connected));
        editor.putInt(stateKey(hash), state)
            .putString(messageKey(hash), message)
            .putLong(bytesInKey(hash), prefs().getLong("bytes_in", 0))
            .putLong(bytesOutKey(hash), prefs().getLong("bytes_out", 0));
        if (state == NativeEngine.STATE_CONNECTING ||
            state == NativeEngine.STATE_CONNECTED) {
            editor.putString("active_profile", hash);
        }
        editor.remove("state")
            .remove("message")
            .remove("bytes_in")
            .remove("bytes_out");
    }

    private List<File> listProfiles() {
        final File[] files = profilesDir.listFiles(
            (dir, name) -> name.endsWith(".ovpn"));
        final List<File> profiles = new ArrayList<>();
        if (files != null) {
            for (File file : files) {
                if (file.isFile() && file.length() > 0) profiles.add(file);
            }
        }
        profiles.sort((left, right) ->
            Long.compare(right.lastModified(), left.lastModified()));
        return profiles;
    }

    private void loadProfiles() {
        try {
            ensureProfilesDir();
            migrateLegacyProfile();
        } catch (Exception error) {
            Log.w(TAG, "Unable to prepare profile storage", error);
        }
        migrateLegacyPreferences();
        final List<File> profiles = listProfiles();
        ensureProfileUsernames(profiles);
        renderProfiles(profiles);
    }

    private void ensureProfileUsernames(List<File> profiles) {
        for (File file : profiles) {
            final String hash = profileHash(file);
            final CredentialStore.Credentials saved = credentialStore.load(hash);
            if (saved != null &&
                (!saved.username.isEmpty() || !saved.password.isEmpty())) {
                continue;
            }
            final String username = profileUsername(file);
            if (username.isEmpty()) continue;
            try {
                credentialStore.save(hash, username, "");
            } catch (Exception error) {
                Log.w(TAG, "Unable to save profile username", error);
            }
        }
    }

    private void renderProfiles(List<File> profiles) {
        profileList.removeAllViews();
        profileCountView.setText(String.valueOf(profiles.size()));
        final LayoutInflater inflater = LayoutInflater.from(this);
        for (File file : profiles) {
            final View item = inflater.inflate(
                R.layout.item_profile, profileList, false);
            bindProfileItem(item, file);
            profileList.addView(item);
        }
        profileEmptyView.setVisibility(profiles.isEmpty()
            ? View.VISIBLE : View.GONE);
    }

    private void refreshProfileRows() {
        for (int index = 0; index < profileList.getChildCount(); index++) {
            final View item = profileList.getChildAt(index);
            final Object tag = item.getTag();
            if (!(tag instanceof String)) continue;
            final File file = findProfileByHash((String) tag);
            if (file != null) bindProfileItem(item, file);
        }
    }

    private void bindProfileItem(View item, File file) {
        final String hash = profileHash(file);
        final String activeHash = activeProfileHash();
        final boolean isActive = hash.equals(activeHash);
        final int state = profileState(hash);
        final long bytesIn = prefs().getLong(bytesInKey(hash), 0);
        final long bytesOut = prefs().getLong(bytesOutKey(hash), 0);
        final long connectedSeconds = connectedSeconds(hash);
        final String message = prefs().getString(messageKey(hash), "");
        final TextView name = item.findViewById(R.id.profileName);
        final TextView meta = item.findViewById(R.id.profileMeta);
        final TextView status = item.findViewById(R.id.profileStatus);
        final ImageView statusIcon = item.findViewById(R.id.profileStatusIcon);
        final Button action = item.findViewById(R.id.profileAction);
        final ImageView delete = item.findViewById(R.id.profileDelete);

        item.setTag(hash);
        name.setText(profileDisplayName(file));
        meta.setText(profileMeta(file));
        status.setText(profileStatusText(
            isActive, state, message, bytesIn, bytesOut, connectedSeconds));
        status.setTextColor(getColor(state == NativeEngine.STATE_FAILED
            ? R.color.red : R.color.muted));
        bindStatusIcon(statusIcon, isActive, state);
        bindActionButton(action, hash, isActive, state);

        delete.setVisibility(isActive ? View.GONE : View.VISIBLE);
        delete.setOnClickListener(view -> confirmDeleteProfile(file));
        action.setOnClickListener(view -> handleProfileAction(file));
        item.setOnClickListener(view -> showProfileDetails(file));
        item.setOnLongClickListener(view -> {
            if (hash.equals(activeProfileHash())) {
                Toast.makeText(this, R.string.profile_busy_hint,
                    Toast.LENGTH_SHORT).show();
            } else {
                confirmDeleteProfile(file);
            }
            return true;
        });
    }

    private void bindStatusIcon(ImageView icon, boolean isActive, int state) {
        if (isActive && state == NativeEngine.STATE_CONNECTED) {
            icon.setBackgroundResource(R.drawable.bg_icon_connected);
            icon.setImageTintList(ColorStateList.valueOf(getColor(R.color.green)));
        } else if (state == NativeEngine.STATE_FAILED) {
            icon.setBackgroundResource(R.drawable.bg_icon_failed);
            icon.setImageTintList(ColorStateList.valueOf(getColor(R.color.red)));
        } else {
            icon.setBackgroundResource(R.drawable.bg_icon_idle);
            icon.setImageTintList(ColorStateList.valueOf(getColor(R.color.accent)));
        }
    }

    private void bindActionButton(Button action,
                                  String hash,
                                  boolean isActive,
                                  int state) {
        final int labelRes;
        final int backgroundRes;
        final int iconRes;
        final int colorRes;
        if (isActive && state == NativeEngine.STATE_CONNECTED) {
            labelRes = R.string.disconnect;
            backgroundRes = R.drawable.bg_button_danger;
            iconRes = R.drawable.ic_stop;
            colorRes = R.color.red;
        } else if (isActive && state == NativeEngine.STATE_CONNECTING) {
            labelRes = R.string.cancel_connecting;
            backgroundRes = R.drawable.bg_button_secondary;
            iconRes = R.drawable.ic_close;
            colorRes = R.color.ink;
        } else if (state == NativeEngine.STATE_FAILED) {
            labelRes = R.string.retry;
            backgroundRes = R.drawable.bg_button_primary;
            iconRes = R.drawable.ic_retry;
            colorRes = R.color.white;
        } else {
            labelRes = R.string.connect;
            backgroundRes = R.drawable.bg_button_primary;
            iconRes = R.drawable.ic_connect;
            colorRes = R.color.white;
        }
        action.setText(labelRes);
        action.setContentDescription(getString(labelRes));
        action.setBackgroundResource(backgroundRes);
        action.setTextColor(getColor(colorRes));
        action.setCompoundDrawablesRelativeWithIntrinsicBounds(iconRes, 0, 0, 0);
        action.setCompoundDrawableTintList(ColorStateList.valueOf(getColor(colorRes)));
        action.setTag(hash);
    }

    private String profileStatusText(boolean isActive,
                                     int state,
                                     String message,
                                     long bytesIn,
                                     long bytesOut,
                                     long connectedSeconds) {
        if (!isActive &&
            (state == NativeEngine.STATE_CONNECTING ||
             state == NativeEngine.STATE_CONNECTED)) {
            return getString(R.string.profile_status_idle);
        }
        switch (state) {
            case NativeEngine.STATE_CONNECTING:
                return getString(R.string.profile_status_connecting);
            case NativeEngine.STATE_CONNECTED:
                return getString(R.string.profile_status_connected_traffic,
                    formatDuration(connectedSeconds),
                    formatBytes(bytesIn), formatBytes(bytesOut));
            case NativeEngine.STATE_FAILED:
                return readableMessage(message, getString(R.string.profile_status_failed));
            case NativeEngine.STATE_DISCONNECTED:
                return getString(R.string.profile_status_disconnected);
            default:
                return getString(R.string.profile_status_idle);
        }
    }

    private void handleProfileAction(File file) {
        final String hash = profileHash(file);
        final String activeHash = activeProfileHash();
        if (!activeHash.isEmpty()) {
            if (!hash.equals(activeHash)) {
                Toast.makeText(this, R.string.profile_busy_hint,
                    Toast.LENGTH_SHORT).show();
                return;
            }
            final int activeState = profileState(activeHash);
            if (activeState == NativeEngine.STATE_CONNECTING ||
                activeState == NativeEngine.STATE_CONNECTED) {
                stopVpn();
            } else {
                Toast.makeText(this, R.string.profile_cleanup_hint,
                    Toast.LENGTH_SHORT).show();
            }
            return;
        }

        final int state = profileState(hash);
        if (state == NativeEngine.STATE_CONNECTING ||
            state == NativeEngine.STATE_CONNECTED) {
            resetProfileState(hash, NativeEngine.STATE_IDLE,
                getString(R.string.not_connected));
            refreshProfileRows();
        }
        connectProfile(file);
    }

    private void connectProfile(File file) {
        final String hash = profileHash(file);
        final CredentialStore.Credentials saved = credentialStore.load(hash);
        if (!profileRequiresCredentials(file)) {
            beginConnection(file, "", "", false);
            return;
        }
        if (saved != null &&
            !saved.username.isEmpty() &&
            !saved.password.isEmpty()) {
            beginConnection(file, saved.username, saved.password, true);
            return;
        }
        showCredentialsDialog(
            file,
            saved == null || saved.username.isEmpty()
                ? profileUsername(file) : saved.username,
            "",
            null);
    }

    private boolean profileRequiresCredentials(File file) {
        try {
            return AUTH_USER_PASS_PATTERN.matcher(
                readFileText(file, 256 * 1024)).find();
        } catch (Exception error) {
            return true;
        }
    }

    private void showCredentialsDialog(File file,
                                       String usernameValue,
                                       String passwordValue,
                                       String reason) {
        if (file == null || !file.isFile()) {
            Toast.makeText(this, "请先导入 .ovpn 配置", Toast.LENGTH_LONG).show();
            return;
        }
        final String hash = profileHash(file);
        final CredentialStore.Credentials saved = credentialStore.load(hash);
        final Dialog dialog = new Dialog(this, R.style.Theme_OpenVPN_Dialog);
        dialog.setContentView(R.layout.dialog_credentials);
        final EditText username = dialog.findViewById(R.id.usernameInput);
        final EditText password = dialog.findViewById(R.id.passwordInput);
        final CheckBox remember = dialog.findViewById(R.id.rememberCredentials);
        final TextView note = dialog.findViewById(R.id.dialogNote);
        final TextView reasonView = dialog.findViewById(R.id.dialogReason);

        String userValue = usernameValue == null || usernameValue.isEmpty()
            ? (saved == null ? "" : saved.username) : usernameValue;
        if (userValue.isEmpty()) userValue = profileUsername(file);
        password.setText(passwordValue == null ? "" : passwordValue);
        username.setText(userValue);
        password.setSelection(password.getText().length());
        password.setSingleLine(true);
        password.setInputType(InputType.TYPE_CLASS_TEXT |
            InputType.TYPE_TEXT_VARIATION_PASSWORD);
        remember.setChecked(true);
        note.setText(saved != null && !saved.password.isEmpty()
            ? R.string.dialog_note_saved : R.string.dialog_note);
        if (reason == null || reason.isEmpty()) {
            reasonView.setVisibility(View.GONE);
        } else {
            reasonView.setText(reason);
            reasonView.setVisibility(View.VISIBLE);
        }

        final Button loginButton = dialog.findViewById(R.id.loginButton);
        final TextWatcher watcher = new TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence value, int start,
                                          int count, int after) {
            }

            @Override
            public void onTextChanged(CharSequence value, int start,
                                      int before, int count) {
            }

            @Override
            public void afterTextChanged(Editable value) {
                loginButton.setEnabled(
                    username.getText().toString().trim().length() > 0 &&
                    password.getText().length() > 0);
            }
        };
        username.addTextChangedListener(watcher);
        password.addTextChangedListener(watcher);
        loginButton.setEnabled(
            username.getText().toString().trim().length() > 0 &&
            password.getText().length() > 0);

        dialog.findViewById(R.id.cancelButton).setOnClickListener(
            view -> dialog.dismiss());
        loginButton.setOnClickListener(view -> {
            final String user = username.getText().toString().trim();
            final String pass = password.getText().toString();
            if (user.isEmpty() || pass.isEmpty()) {
                Toast.makeText(this, R.string.credentials_incomplete,
                    Toast.LENGTH_SHORT).show();
                return;
            }
            pendingUsername = user;
            pendingPassword = pass;
            pendingProfileHash = hash;
            pendingRememberCredentials = remember.isChecked();
            authPromptedHash = null;
            dialog.dismiss();
            ensureVpnPermission();
        });

        showStyledDialog(dialog);
    }

    private void beginConnection(File file,
                                 String username,
                                 String password,
                                 boolean remember) {
        pendingUsername = username == null ? "" : username;
        pendingPassword = password == null ? "" : password;
        pendingProfileHash = profileHash(file);
        pendingRememberCredentials = remember;
        authPromptedHash = null;
        deferredAuthProfileHash = null;
        deferredAuthUsername = null;
        ensureVpnPermission();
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
        final String hash = pendingProfileHash;
        final File profile = hash == null ? null : findProfileByHash(hash);
        if (profile == null || !profile.isFile()) {
            clearPendingCredentials();
            Toast.makeText(this, "请先导入 .ovpn 配置", Toast.LENGTH_LONG).show();
            return;
        }
        final String activeHash = activeProfileHash();
        if (!activeHash.isEmpty() && !activeHash.equals(hash)) {
            clearPendingCredentials();
            Toast.makeText(this, R.string.profile_busy_hint,
                Toast.LENGTH_SHORT).show();
            return;
        }

        prefs().edit()
            .putString("active_profile", hash)
            .putBoolean("connection_counted", false)
            .putInt(stateKey(hash), NativeEngine.STATE_CONNECTING)
            .putString(messageKey(hash), getString(R.string.profile_status_connecting))
            .putLong(bytesInKey(hash), 0)
            .putLong(bytesOutKey(hash), 0)
            .remove(connectedSinceKey(hash))
            .apply();
        refreshProfileRows();

        final Intent intent = new Intent(this, OpenVpnService.class)
            .setAction(OpenVpnService.ACTION_CONNECT)
            .putExtra(OpenVpnService.EXTRA_PROFILE_HASH, hash)
            .putExtra(OpenVpnService.EXTRA_PROFILE, profile.getAbsolutePath())
            .putExtra(OpenVpnService.EXTRA_USERNAME,
                pendingUsername == null ? "" : pendingUsername)
            .putExtra(OpenVpnService.EXTRA_PASSWORD,
                pendingPassword == null ? "" : pendingPassword);
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(intent);
            } else {
                startService(intent);
            }
        } catch (Exception error) {
            final String message = error.getMessage() == null
                ? "无法启动 VPN 服务" : error.getMessage();
            markProfileFailed(hash, message);
            clearPendingCredentials();
            refreshProfileRows();
            Toast.makeText(this, message, Toast.LENGTH_LONG).show();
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

    private void handleServiceStatus(String hash,
                                     int state,
                                     String message,
                                     long bytesIn,
                                     long bytesOut) {
        if (state == NativeEngine.STATE_CONNECTING) {
            resetTrafficHistory(hash);
        } else {
            recordTraffic(hash, bytesIn, bytesOut);
        }
        if (state == NativeEngine.STATE_CONNECTED) {
            if (!prefs().contains(connectedSinceKey(hash))) {
                prefs().edit()
                    .putLong(connectedSinceKey(hash), System.currentTimeMillis())
                    .apply();
            }
        } else if (state == NativeEngine.STATE_FAILED ||
            state == NativeEngine.STATE_DISCONNECTED ||
            state == NativeEngine.STATE_IDLE) {
            prefs().edit().remove(connectedSinceKey(hash)).apply();
        }
        if (state == NativeEngine.STATE_CONNECTED &&
            !prefs().getBoolean("connection_counted", false)) {
            prefs().edit()
                .putBoolean("connection_counted", true)
                .putInt(connectionCountKey(hash),
                    prefs().getInt(connectionCountKey(hash), 0) + 1)
                .apply();
        } else if (state == NativeEngine.STATE_FAILED ||
            state == NativeEngine.STATE_DISCONNECTED) {
            prefs().edit().remove("connection_counted").apply();
        }
        refreshProfileRows();
        refreshOpenDetails(hash);
        if (state == NativeEngine.STATE_CONNECTED &&
            hash.equals(pendingProfileHash)) {
            persistConnectedCredentials();
            authPromptedHash = null;
            return;
        }
        if (state != NativeEngine.STATE_FAILED &&
            state != NativeEngine.STATE_DISCONNECTED) {
            return;
        }

        final boolean authFailure =
            state == NativeEngine.STATE_FAILED && isAuthenticationFailure(message);
        String username = "";
        if (hash.equals(pendingProfileHash)) {
            username = pendingUsername == null ? "" : pendingUsername;
            clearPendingCredentials();
        } else if (authFailure) {
            final CredentialStore.Credentials saved = credentialStore.load(hash);
            if (saved != null) username = saved.username;
        }
        if (!authFailure) return;
        if (username.isEmpty()) {
            final File profile = findProfileByHash(hash);
            if (profile != null) username = profileUsername(profile);
        }

        if (hash.equals(authPromptedHash)) return;
        authPromptedHash = hash;
        final File profile = findProfileByHash(hash);
        if (profile == null) return;
        if (resumed) {
            showCredentialsDialog(profile, username, "",
                getString(R.string.auth_failed_message));
        } else {
            deferredAuthProfileHash = hash;
            deferredAuthUsername = username;
        }
    }

    private void promptDeferredCredentials() {
        if (deferredAuthProfileHash == null) return;
        final String hash = deferredAuthProfileHash;
        final String username = deferredAuthUsername == null
            ? "" : deferredAuthUsername;
        deferredAuthProfileHash = null;
        deferredAuthUsername = null;
        final File profile = findProfileByHash(hash);
        if (profile != null) {
            showCredentialsDialog(profile, username, "",
                getString(R.string.auth_failed_message));
        }
    }

    private void persistConnectedCredentials() {
        if (pendingProfileHash == null) return;
        try {
            credentialStore.save(
                pendingProfileHash,
                pendingUsername == null ? "" : pendingUsername,
                pendingRememberCredentials && pendingPassword != null
                    ? pendingPassword : "");
        } catch (Exception error) {
            Log.w(TAG, "Unable to save credentials", error);
            Toast.makeText(this,
                "连接成功，但凭据保存失败", Toast.LENGTH_LONG).show();
        }
        clearPendingCredentials();
    }

    private void clearPendingCredentials() {
        pendingUsername = null;
        pendingPassword = null;
        pendingProfileHash = null;
        pendingRememberCredentials = false;
    }

    private void showProfileDetails(File file) {
        if (file == null || !file.isFile()) return;
        if (detailDialog != null && detailDialog.isShowing()) {
            detailDialog.dismiss();
        }
        final String hash = profileHash(file);
        final Dialog dialog = new Dialog(this, R.style.Theme_OpenVPN_Dialog);
        dialog.setContentView(R.layout.dialog_profile_details);
        detailDialog = dialog;
        detailDialogHash = hash;
        detailNameView = dialog.findViewById(R.id.detailName);
        detailStateView = dialog.findViewById(R.id.detailState);
        detailRowsView = dialog.findViewById(R.id.detailRows);
        detailForgetView = dialog.findViewById(R.id.detailForget);
        detailDeleteView = dialog.findViewById(R.id.detailDelete);
        detailTrafficChart = dialog.findViewById(R.id.detailTrafficChart);
        final Button renameButton = dialog.findViewById(R.id.detailRename);
        final Button exportButton = dialog.findViewById(R.id.detailExport);

        dialog.findViewById(R.id.detailClose)
            .setOnClickListener(view -> dialog.dismiss());
        renameButton.setOnClickListener(view -> showRenameDialog(file));
        exportButton.setOnClickListener(view -> openExportPicker(file));
        detailForgetView.setOnClickListener(
            view -> confirmForgetCredentials(file));
        detailDeleteView.setOnClickListener(view -> {
            if (hash.equals(activeProfileHash())) {
                Toast.makeText(this, R.string.profile_busy_hint,
                    Toast.LENGTH_SHORT).show();
                return;
            }
            dialog.dismiss();
            confirmDeleteProfile(file);
        });
        dialog.setOnDismissListener(ignored -> {
            if (detailDialog == dialog) {
                detailDialog = null;
                detailDialogHash = null;
                detailNameView = null;
                detailStateView = null;
                detailRowsView = null;
                detailForgetView = null;
                detailDeleteView = null;
                detailTrafficChart = null;
            }
        });

        renderProfileDetails(file);
        showStyledDialog(dialog);
        final Window window = dialog.getWindow();
        if (window != null) {
            final int width = Math.min(
                getResources().getDisplayMetrics().widthPixels - dp(48), dp(420));
            final int maxHeight = Math.min(
                getResources().getDisplayMetrics().heightPixels - dp(96), dp(760));
            window.setLayout(width, maxHeight);
        }
    }

    private void renderProfileDetails(File file) {
        if (detailRowsView == null || file == null || !file.isFile()) return;
        final String hash = profileHash(file);
        final int state = profileState(hash);
        final long bytesIn = prefs().getLong(bytesInKey(hash), 0);
        final long bytesOut = prefs().getLong(bytesOutKey(hash), 0);
        final String message = prefs().getString(messageKey(hash), "");
        final long connectedSeconds = connectedSeconds(hash);
        final boolean isActive = hash.equals(activeProfileHash());
        final CredentialStore.Credentials saved = credentialStore.load(hash);
        final String profileUser = profileUsername(file);
        final String username = saved != null && !saved.username.isEmpty()
            ? saved.username : profileUser;

        detailNameView.setText(profileDisplayName(file));
        detailStateView.setText(profileStatusText(
            isActive, state, message, bytesIn, bytesOut, connectedSeconds));
        detailStateView.setTextColor(getColor(state == NativeEngine.STATE_FAILED
            ? R.color.red : R.color.muted));

        detailRowsView.removeAllViews();
        addDetailRow("服务器", profileRemote(file));
        addDetailRow("用户名", username.isEmpty() ? "配置未提供" : username);
        addDetailRow("密码", saved != null && !saved.password.isEmpty()
            ? "已加密保存" : "未保存");
        addDetailRow("流量", "↓ " + formatBytes(bytesIn) +
            "    ↑ " + formatBytes(bytesOut));
        addDetailRow("连接时长",
            isActive && state == NativeEngine.STATE_CONNECTED
                ? formatDuration(connectedSeconds) : "—");
        addDetailRow("连接记录",
            prefs().getInt(connectionCountKey(hash), 0) + " 次");
        addDetailRow("配置文件", formatBytes(file.length()) +
            " · " + profileLineCount(file) + " 行");
        addDetailRow("路由信息", profileRouteSummary(file));
        addDetailRow("存储位置", "应用私有目录");
        if (state == NativeEngine.STATE_FAILED && message != null &&
            !message.isEmpty()) {
            addDetailRow("错误信息",
                readableMessage(message, getString(R.string.profile_status_failed)));
        }

        final boolean hasSavedCredential = saved != null &&
            (!saved.username.isEmpty() || !saved.password.isEmpty());
        detailForgetView.setEnabled(hasSavedCredential);
        detailForgetView.setAlpha(hasSavedCredential ? 1f : 0.45f);
        final boolean canDelete = !hash.equals(activeProfileHash());
        detailDeleteView.setEnabled(canDelete);
        detailDeleteView.setAlpha(canDelete ? 1f : 0.45f);
        refreshTrafficChart(hash);
    }

    private void refreshOpenDetails(String hash) {
        if (detailDialog == null || !detailDialog.isShowing() ||
            detailDialogHash == null || !detailDialogHash.equals(hash)) {
            return;
        }
        final File profile = findProfileByHash(hash);
        if (profile != null) renderProfileDetails(profile);
    }

    private String currentAppVersion() {
        try {
            final android.content.pm.PackageInfo info =
                getPackageManager().getPackageInfo(getPackageName(), 0);
            return info.versionName == null ? "0.0.0" : info.versionName;
        } catch (Exception error) {
            return "0.0.0";
        }
    }

    private int currentAppBuild() {
        try {
            final android.content.pm.PackageInfo info =
                getPackageManager().getPackageInfo(getPackageName(), 0);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                return (int) info.getLongVersionCode();
            }
            return info.versionCode;
        } catch (Exception error) {
            return 0;
        }
    }

    private void showAboutDialog() {
        if (aboutDialog != null && aboutDialog.isShowing()) return;
        final Dialog dialog = new Dialog(this, R.style.Theme_OpenVPN_Dialog);
        dialog.setContentView(R.layout.dialog_about);
        aboutDialog = dialog;
        aboutVersionView = dialog.findViewById(R.id.aboutVersion);
        aboutUpdateMessageView = dialog.findViewById(R.id.aboutUpdateMessage);
        aboutCheckUpdateView = dialog.findViewById(R.id.aboutCheckUpdate);
        aboutUpdateActionView = dialog.findViewById(R.id.aboutUpdateAction);

        aboutVersionView.setText(getString(
            R.string.about_version, currentAppVersion(), currentAppBuild()));
        dialog.findViewById(R.id.aboutClose)
            .setOnClickListener(view -> dialog.dismiss());
        aboutCheckUpdateView.setOnClickListener(view -> checkForUpdates());
        aboutUpdateActionView.setOnClickListener(
            view -> openUpdateDestination());
        dialog.setOnDismissListener(ignored -> {
            if (aboutDialog == dialog) {
                aboutDialog = null;
                aboutVersionView = null;
                aboutUpdateMessageView = null;
                aboutCheckUpdateView = null;
                aboutUpdateActionView = null;
            }
        });
        renderAboutUpdate();
        showStyledDialog(dialog);
    }

    private void renderAboutUpdate() {
        if (aboutUpdateMessageView == null ||
            aboutCheckUpdateView == null ||
            aboutUpdateActionView == null) {
            return;
        }
        aboutUpdateMessageView.setText(
            updateResult.message == null || updateResult.message.isEmpty()
                ? getString(R.string.update_idle_message)
                : updateResult.message);
        aboutCheckUpdateView.setText(updateCheckRunning
            ? R.string.checking_update : R.string.check_update);
        aboutCheckUpdateView.setEnabled(!updateCheckRunning);
        aboutCheckUpdateView.setAlpha(updateCheckRunning ? 0.55f : 1f);
        final boolean showAction = updateResult.updateAvailable();
        aboutUpdateActionView.setVisibility(showAction
            ? View.VISIBLE : View.GONE);
        if (showAction) {
            aboutUpdateActionView.setText(updateResult.assetAvailable()
                ? R.string.download_update : R.string.open_release_page);
        }
    }

    private void checkForUpdates() {
        if (updateCheckRunning ||
            updateExecutor == null ||
            updateExecutor.isShutdown()) {
            return;
        }
        updateCheckRunning = true;
        updateResult = new UpdateChecker.Result(
            UpdateChecker.State.CHECKING,
            "正在检查更新…",
            null, null, null);
        renderAboutUpdate();

        final String version = currentAppVersion();
        try {
            updateExecutor.execute(() -> {
                final UpdateChecker.Result result =
                    UpdateChecker.check(version);
                runOnUiThread(() -> {
                    if (activityDestroyed) return;
                    updateCheckRunning = false;
                    updateResult = result;
                    renderAboutUpdate();
                });
            });
        } catch (Exception error) {
            updateCheckRunning = false;
            updateResult = new UpdateChecker.Result(
                UpdateChecker.State.ERROR,
                "无法检查更新：网络请求失败",
                null, null, null);
            renderAboutUpdate();
        }
    }

    private void openUpdateDestination() {
        if (!updateResult.updateAvailable()) return;
        final String destination = updateResult.assetUrl == null
            ? updateResult.releaseUrl : updateResult.assetUrl;
        final String target = destination == null
            ? UpdateChecker.RELEASES_URL : destination;
        try {
            startActivity(new Intent(
                Intent.ACTION_VIEW, Uri.parse(target)));
        } catch (Exception error) {
            Toast.makeText(
                this, R.string.release_page_open_failed,
                Toast.LENGTH_LONG).show();
        }
    }

    private void recordTraffic(String hash, long bytesIn, long bytesOut) {
        final long now = System.currentTimeMillis();
        TrafficHistory history = trafficHistories.get(hash);
        if (history == null) {
            history = new TrafficHistory();
            trafficHistories.put(hash, history);
        }
        float downRate = 0f;
        float upRate = 0f;
        if (history.lastTime > 0 && now > history.lastTime) {
            final float seconds = (now - history.lastTime) / 1000f;
            downRate = Math.max(0f, (bytesIn - history.lastBytesIn) / seconds);
            upRate = Math.max(0f, (bytesOut - history.lastBytesOut) / seconds);
        }
        history.lastTime = now;
        history.lastBytesIn = bytesIn;
        history.lastBytesOut = bytesOut;
        history.down.add(downRate);
        history.up.add(upRate);
        while (history.down.size() > 60) history.down.remove(0);
        while (history.up.size() > 60) history.up.remove(0);
    }

    private void resetTrafficHistory(String hash) {
        trafficHistories.remove(hash);
        refreshTrafficChart(hash);
    }

    private void refreshTrafficChart(String hash) {
        if (detailTrafficChart == null || detailDialogHash == null ||
            !detailDialogHash.equals(hash)) {
            return;
        }
        final TrafficHistory history = trafficHistories.get(hash);
        if (history == null) {
            detailTrafficChart.setTraffic(
                new ArrayList<>(), new ArrayList<>());
        } else {
            detailTrafficChart.setTraffic(
                new ArrayList<>(history.down), new ArrayList<>(history.up));
        }
    }

    private void addDetailRow(String labelText, String valueText) {
        if (detailRowsView == null) return;
        final LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setPadding(0, dp(5), 0, dp(5));

        final TextView label = new TextView(this);
        label.setText(labelText);
        label.setTextColor(getColor(R.color.muted));
        label.setTextSize(13);
        label.setLayoutParams(new LinearLayout.LayoutParams(
            dp(72), LinearLayout.LayoutParams.WRAP_CONTENT));
        row.addView(label);

        final TextView value = new TextView(this);
        value.setText(valueText == null ? "" : valueText);
        value.setTextColor(getColor(R.color.ink));
        value.setTextSize(13);
        value.setTextIsSelectable(true);
        value.setLayoutParams(new LinearLayout.LayoutParams(
            0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
        row.addView(value);
        detailRowsView.addView(row);
    }

    private String profileRemote(File file) {
        try {
            final Matcher matcher = REMOTE_PATTERN.matcher(
                readFileText(file, 256 * 1024));
            if (matcher.find()) {
                return matcher.group(1) + ":" + matcher.group(2);
            }
        } catch (Exception error) {
            Log.w(TAG, "Unable to read profile remote", error);
        }
        return "未读取";
    }

    private int profileLineCount(File file) {
        try {
            final String content = readFileText(file, MAX_PROFILE_BYTES);
            int count = 1;
            for (int index = 0; index < content.length(); index++) {
                if (content.charAt(index) == '\n') count++;
            }
            return count;
        } catch (Exception error) {
            return 0;
        }
    }

    private String profileRouteSummary(File file) {
        try {
            final String content = readFileText(file, MAX_PROFILE_BYTES);
            int routes = 0;
            int dns = 0;
            boolean redirect = false;
            final String[] lines = content.split("\\r?\\n");
            for (String line : lines) {
                final String value = line.trim();
                if (value.startsWith("route ") ||
                    value.startsWith("route-ipv6 ")) {
                    routes++;
                } else if (value.startsWith("redirect-gateway")) {
                    redirect = true;
                } else if (value.startsWith("dhcp-option DNS ")) {
                    dns++;
                }
            }
            if (routes == 0 && !redirect && dns == 0) return "由服务器推送";
            final StringBuilder result = new StringBuilder();
            result.append(routes).append(" 条路由");
            if (redirect) result.append(" · 全流量");
            if (dns > 0) result.append(" · ").append(dns).append(" 个 DNS");
            return result.toString();
        } catch (Exception error) {
            return "未读取";
        }
    }

    private void showRenameDialog(File file) {
        final Dialog dialog = new Dialog(this, R.style.Theme_OpenVPN_Dialog);
        dialog.setContentView(R.layout.dialog_rename);
        final EditText input = dialog.findViewById(R.id.renameInput);
        input.setText(profileDisplayName(file));
        input.setSelection(input.getText().length());
        dialog.findViewById(R.id.renameCancel)
            .setOnClickListener(view -> dialog.dismiss());
        dialog.findViewById(R.id.renameSave).setOnClickListener(view -> {
            final String name = input.getText().toString().trim();
            if (name.isEmpty()) {
                Toast.makeText(this, "连接名称不能为空",
                    Toast.LENGTH_SHORT).show();
                return;
            }
            prefs().edit()
                .putString(profileNameKey(profileHash(file)), name)
                .apply();
            refreshProfileRows();
            renderProfileDetails(file);
            dialog.dismiss();
            Toast.makeText(this, "连接名称已更新",
                Toast.LENGTH_SHORT).show();
        });
        showStyledDialog(dialog);
    }

    private void confirmForgetCredentials(File file) {
        if (file == null || !file.isFile()) return;
        final Dialog dialog = new Dialog(this, R.style.Theme_OpenVPN_Dialog);
        dialog.setContentView(R.layout.dialog_confirm);
        final TextView title = dialog.findViewById(R.id.confirmTitle);
        final TextView message = dialog.findViewById(R.id.confirmMessage);
        final Button confirm = dialog.findViewById(R.id.confirmDelete);
        title.setText(R.string.forget_credentials_title);
        message.setText(R.string.forget_credentials_message);
        confirm.setText(R.string.delete);
        dialog.findViewById(R.id.confirmCancel)
            .setOnClickListener(view -> dialog.dismiss());
        confirm.setOnClickListener(view -> {
            final String hash = profileHash(file);
            credentialStore.remove(hash);
            Toast.makeText(this, R.string.forget_credentials_done,
                Toast.LENGTH_SHORT).show();
            renderProfileDetails(file);
            refreshProfileRows();
            dialog.dismiss();
        });
        showStyledDialog(dialog);
    }

    private void openExportPicker(File file) {
        if (file == null || !file.isFile()) return;
        pendingExportHash = profileHash(file);
        String name = profileDisplayName(file);
        if (!name.toLowerCase(Locale.US).endsWith(".ovpn")) {
            name += ".ovpn";
        }
        name = name.replaceAll("[\\\\/:*?\"<>|]", "_");
        final Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/octet-stream")
            .putExtra(Intent.EXTRA_TITLE, name);
        startActivityForResult(intent, REQUEST_EXPORT_PROFILE);
    }

    private void exportProfile(String hash, Uri uri) {
        final File file = findProfileByHash(hash);
        if (file == null || !file.isFile()) {
            Toast.makeText(this, "配置文件不可用", Toast.LENGTH_LONG).show();
            return;
        }
        try {
            final byte[] content = readFileBytes(file, MAX_PROFILE_BYTES);
            try (OutputStream output =
                     getContentResolver().openOutputStream(uri, "wt")) {
                if (output == null) {
                    throw new IllegalStateException("无法写入导出文件");
                }
                output.write(content);
                output.flush();
            }
            Toast.makeText(this, "配置已导出", Toast.LENGTH_SHORT).show();
        } catch (Exception error) {
            Toast.makeText(this,
                error.getMessage() == null ? "配置导出失败" : error.getMessage(),
                Toast.LENGTH_LONG).show();
        }
    }

    private void confirmDeleteProfile(File file) {
        if (profileHash(file).equals(activeProfileHash())) {
            Toast.makeText(this, R.string.profile_busy_hint,
                Toast.LENGTH_SHORT).show();
            return;
        }
        final Dialog dialog = new Dialog(this, R.style.Theme_OpenVPN_Dialog);
        dialog.setContentView(R.layout.dialog_confirm);
        final TextView message = dialog.findViewById(R.id.confirmMessage);
        message.setText(getString(
            R.string.delete_profile_message, profileDisplayName(file)));
        dialog.findViewById(R.id.confirmCancel)
            .setOnClickListener(view -> dialog.dismiss());
        dialog.findViewById(R.id.confirmDelete).setOnClickListener(view -> {
            deleteProfile(file);
            dialog.dismiss();
        });
        showStyledDialog(dialog);
    }

    private void deleteProfile(File file) {
        final String hash = profileHash(file);
        if (hash.equals(activeProfileHash())) {
            Toast.makeText(this, R.string.profile_busy_hint,
                Toast.LENGTH_SHORT).show();
            return;
        }
        if (file.exists() && !file.delete()) {
            Toast.makeText(this, "无法删除配置", Toast.LENGTH_LONG).show();
            return;
        }
        prefs().edit()
            .remove(profileNameKey(hash))
            .remove(stateKey(hash))
            .remove(messageKey(hash))
            .remove(bytesInKey(hash))
            .remove(bytesOutKey(hash))
            .remove(connectionCountKey(hash))
            .remove(connectedSinceKey(hash))
            .remove("profile_username_" + hash)
            .apply();
        trafficHistories.remove(hash);
        credentialStore.remove(hash);
        loadProfiles();
        Toast.makeText(this, R.string.profile_deleted, Toast.LENGTH_SHORT).show();
    }

    private void resetProfileState(String hash, int state, String message) {
        final SharedPreferences.Editor editor = prefs().edit()
            .putInt(stateKey(hash), state)
            .putString(messageKey(hash), message)
            .putLong(bytesInKey(hash), 0)
            .putLong(bytesOutKey(hash), 0);
        editor.remove(connectedSinceKey(hash));
        if (hash.equals(activeProfileHash())) editor.remove("active_profile");
        editor.apply();
    }

    private void markProfileFailed(String hash, String message) {
        prefs().edit()
            .putInt(stateKey(hash), NativeEngine.STATE_FAILED)
            .putString(messageKey(hash), message)
            .remove(connectedSinceKey(hash))
            .remove("active_profile")
            .apply();
    }

    private String activeProfileHash() {
        final String value = prefs().getString("active_profile", "");
        return value == null ? "" : value;
    }

    private int profileState(String hash) {
        return prefs().getInt(stateKey(hash), NativeEngine.STATE_IDLE);
    }

    private File findProfileByHash(String hash) {
        if (hash == null || hash.isEmpty()) return null;
        for (File file : listProfiles()) {
            if (profileHash(file).equals(hash)) return file;
        }
        return null;
    }

    private String profileDisplayName(File file) {
        final String name = prefs().getString(profileNameKey(profileHash(file)), "");
        return name == null || name.isEmpty() ? "OpenVPN 配置" : name;
    }

    private String profileMeta(File file) {
        try {
            final Matcher matcher = REMOTE_PATTERN.matcher(
                readFileText(file, 256 * 1024));
            if (matcher.find()) {
                return "服务器 " + matcher.group(1) + ":" + matcher.group(2);
            }
            return "本地配置 · " + file.length() + " 字节";
        } catch (Exception error) {
            return "配置读取失败";
        }
    }

    private String profileUsername(File file) {
        try {
            final String content = readFileText(file, 256 * 1024);
            final Matcher comment = PROFILE_USERNAME_PATTERN.matcher(content);
            if (comment.find()) return comment.group(1).trim();
            final Matcher block = AUTH_USER_PASS_BLOCK_PATTERN.matcher(content);
            if (!block.find()) return "";
            final String[] lines = block.group(1).split("\\r?\\n");
            for (String line : lines) {
                final String value = line.trim();
                if (!value.isEmpty()) return value;
            }
        } catch (Exception error) {
            Log.w(TAG, "Unable to read profile username", error);
        }
        return "";
    }

    private String profileHash(File file) {
        final String name = file.getName();
        return name.endsWith(".ovpn")
            ? name.substring(0, name.length() - 5) : name;
    }

    private String profileNameKey(String hash) {
        return "profile_name_" + hash;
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

    private String connectionCountKey(String hash) {
        return "connection_count_" + hash;
    }

    private String connectedSinceKey(String hash) {
        return "connected_since_" + hash;
    }

    private long connectedSeconds(String hash) {
        final long since = prefs().getLong(connectedSinceKey(hash), 0);
        if (since <= 0) return 0;
        return Math.max(0, (System.currentTimeMillis() - since) / 1000);
    }

    private String formatDuration(long seconds) {
        final long value = Math.max(0, seconds);
        final long hours = value / 3600;
        final long minutes = value % 3600 / 60;
        final long remaining = value % 60;
        if (hours > 0) {
            return String.format(
                Locale.US, "%d:%02d:%02d", hours, minutes, remaining);
        }
        return String.format(Locale.US, "%02d:%02d", minutes, remaining);
    }

    private String sha256(byte[] content) throws Exception {
        final byte[] digest = MessageDigest.getInstance("SHA-256").digest(content);
        final char[] hex = "0123456789abcdef".toCharArray();
        final StringBuilder result = new StringBuilder(digest.length * 2);
        for (byte value : digest) {
            result.append(hex[(value >> 4) & 0x0f]).append(hex[value & 0x0f]);
        }
        return result.toString();
    }

    private byte[] readFileBytes(File file, int maxBytes) throws Exception {
        try (InputStream input = new FileInputStream(file);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            final byte[] buffer = new byte[8192];
            int total = 0;
            int count;
            while ((count = input.read(buffer)) != -1) {
                total += count;
                if (total > maxBytes) {
                    throw new IllegalArgumentException("配置文件不能超过 4 MB");
                }
                output.write(buffer, 0, count);
            }
            return output.toByteArray();
        }
    }

    private String readFileText(File file, int maxBytes) throws Exception {
        return new String(readFileBytes(file, maxBytes), "UTF-8");
    }

    private void writeFile(File file, byte[] content) throws Exception {
        try (FileOutputStream output = new FileOutputStream(file)) {
            output.write(content);
            output.getFD().sync();
        }
    }

    private void showStyledDialog(Dialog dialog) {
        dialog.setOnShowListener(ignored -> {
            final Window window = dialog.getWindow();
            if (window == null) return;
            window.setGravity(Gravity.CENTER);
            window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            final WindowManager.LayoutParams attributes = window.getAttributes();
            attributes.dimAmount = 0.35f;
            window.setAttributes(attributes);
            window.setLayout(
                Math.min(getResources().getDisplayMetrics().widthPixels - dp(48), dp(420)),
                WindowManager.LayoutParams.WRAP_CONTENT);
        });
        dialog.show();
    }

    private boolean isAuthenticationFailure(String message) {
        return message != null &&
            AUTH_FAILURE_PATTERN.matcher(message).find();
    }

    private String readableMessage(String message, String fallback) {
        final String text = message == null ? "" : message.trim();
        if (AUTH_FAILURE_READABLE_PATTERN.matcher(text).find()) {
            return getString(R.string.auth_failed_message);
        }
        if (TIMEOUT_PATTERN.matcher(text).find()) {
            return getString(R.string.connection_timeout_message);
        }
        if (UNREACHABLE_PATTERN.matcher(text).find()) {
            return getString(R.string.connection_unreachable_message);
        }
        if (text.isEmpty() ||
            text.length() > 180 ||
            text.contains("SetupClient") ||
            text.startsWith("{") ||
            text.startsWith("[")) {
            return fallback;
        }
        return text;
    }

    private String formatBytes(long bytes) {
        if (bytes < 1024) return bytes + " B";
        if (bytes < 1024 * 1024) {
            return String.format(Locale.US, "%.1f KB", bytes / 1024.0);
        }
        if (bytes < 1024L * 1024 * 1024) {
            return String.format(Locale.US, "%.1f MB",
                bytes / (1024.0 * 1024.0));
        }
        return String.format(Locale.US, "%.1f GB",
            bytes / (1024.0 * 1024.0 * 1024.0));
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private static final class TrafficHistory {
        final List<Float> down = new ArrayList<>();
        final List<Float> up = new ArrayList<>();
        long lastTime;
        long lastBytesIn;
        long lastBytesOut;
    }
}
