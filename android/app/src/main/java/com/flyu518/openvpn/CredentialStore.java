package com.flyu518.openvpn;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

final class CredentialStore {
    private static final String PREFS_NAME = "vpn_credentials";
    private static final String KEY_ALIAS = "openvpn_credentials_v1";
    private static final String TRANSFORMATION = "AES/GCM/NoPadding";
    private static final int GCM_TAG_BITS = 128;
    private static final int IV_BYTES = 12;

    private final SharedPreferences prefs;

    CredentialStore(Context context) {
        prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    void save(String profileHash, String username, String password) throws Exception {
        final JSONObject value = new JSONObject()
            .put("username", username)
            .put("password", password);
        final byte[] plain = value.toString().getBytes(StandardCharsets.UTF_8);

        final Cipher cipher = Cipher.getInstance(TRANSFORMATION);
        cipher.init(Cipher.ENCRYPT_MODE, key());
        final byte[] iv = cipher.getIV();
        if (iv == null || iv.length != IV_BYTES) {
            throw new IllegalStateException("凭据加密失败");
        }
        final byte[] encrypted = cipher.doFinal(plain);
        final byte[] payload = new byte[iv.length + encrypted.length];
        System.arraycopy(iv, 0, payload, 0, iv.length);
        System.arraycopy(encrypted, 0, payload, iv.length, encrypted.length);
        prefs.edit()
            .putString(profileKey(profileHash),
                Base64.encodeToString(payload, Base64.NO_WRAP))
            .apply();
    }

    Credentials load(String profileHash) {
        final String encoded = prefs.getString(profileKey(profileHash), null);
        if (encoded == null) return null;
        try {
            final byte[] payload = Base64.decode(encoded, Base64.NO_WRAP);
            if (payload.length <= IV_BYTES) throw new IllegalArgumentException("凭据格式无效");
            final Cipher cipher = Cipher.getInstance(TRANSFORMATION);
            cipher.init(Cipher.DECRYPT_MODE, key(),
                new GCMParameterSpec(GCM_TAG_BITS, payload, 0, IV_BYTES));
            final byte[] plain = cipher.doFinal(
                payload, IV_BYTES, payload.length - IV_BYTES);
            final JSONObject value = new JSONObject(
                new String(plain, StandardCharsets.UTF_8));
            return new Credentials(
                value.optString("username"), value.optString("password"));
        } catch (Exception error) {
            remove(profileHash);
            return null;
        }
    }

    void remove(String profileHash) {
        prefs.edit().remove(profileKey(profileHash)).apply();
    }

    private SecretKey key() throws Exception {
        final KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (!store.containsAlias(KEY_ALIAS)) {
            final KeyGenerator generator = KeyGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setUserAuthenticationRequired(false)
                .build());
            generator.generateKey();
        }
        return (SecretKey) store.getKey(KEY_ALIAS, null);
    }

    private String profileKey(String profileHash) {
        return "profile_" + profileHash;
    }

    static final class Credentials {
        final String username;
        final String password;

        Credentials(String username, String password) {
            this.username = username == null ? "" : username;
            this.password = password == null ? "" : password;
        }
    }
}
