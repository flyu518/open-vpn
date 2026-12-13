package com.flyu518.openvpn;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

final class UpdateChecker {
    static final String RELEASES_URL = "https://github.com/flyu518/open-vpn/releases";

    enum State {
        IDLE,
        CHECKING,
        AVAILABLE,
        UP_TO_DATE,
        NO_RELEASE,
        ERROR
    }

    static final class Result {
        final State state;
        final String message;
        final String releaseUrl;
        final String assetUrl;
        final String assetName;

        Result(State state, String message, String releaseUrl, String assetUrl, String assetName) {
            this.state = state;
            this.message = message;
            this.releaseUrl = releaseUrl;
            this.assetUrl = assetUrl;
            this.assetName = assetName;
        }

        static Result idle() {
            return new Result(State.IDLE, "", null, null, null);
        }

        boolean updateAvailable() {
            return state == State.AVAILABLE;
        }

        boolean assetAvailable() {
            return assetUrl != null && assetName != null;
        }
    }

    private static final String API_URL =
        "https://api.github.com/repos/flyu518/open-vpn/releases/latest";
    private static final String LATEST_RELEASE_PAGE =
        "https://github.com/flyu518/open-vpn/releases/latest";
    private static final int MAX_PAYLOAD_BYTES = 1024 * 1024;
    private static final double MAX_ASSET_BYTES = 512.0 * 1024.0 * 1024.0;
    private static final Pattern RELEASE_VERSION = Pattern.compile(
        "^v?(\\d+)\\.(\\d+)\\.(\\d+)$");
    private static final Pattern CURRENT_VERSION = Pattern.compile(
        "^(\\d+)\\.(\\d+)\\.(\\d+)(?:[-+].*)?$");
    private static final Pattern SHA256_DIGEST = Pattern.compile(
        "^sha256:[0-9a-fA-F]{64}$");

    private UpdateChecker() {
    }

    static Result check(String currentVersion) {
        HttpURLConnection connection = null;
        try {
            final URL url = new URL(
                API_URL + "?ts=" + System.currentTimeMillis());
            connection = (HttpURLConnection) url.openConnection();
            connection.setRequestMethod("GET");
            connection.setConnectTimeout(15000);
            connection.setReadTimeout(30000);
            connection.setInstanceFollowRedirects(true);
            connection.setUseCaches(false);
            connection.setRequestProperty("Accept", "application/vnd.github+json");
            connection.setRequestProperty("Cache-Control", "no-cache");
            connection.setRequestProperty("Pragma", "no-cache");
            connection.setRequestProperty("User-Agent", "OpenVPN/" + currentVersion);

            final int statusCode = connection.getResponseCode();
            final byte[] payload = readLimited(
                statusCode >= 400
                    ? connection.getErrorStream()
                    : connection.getInputStream(),
                MAX_PAYLOAD_BYTES);
            if (statusCode == HttpURLConnection.HTTP_NOT_FOUND) {
                if (isGitHubNotFound(payload)) {
                    return new Result(
                        State.NO_RELEASE,
                        "GitHub 上暂时没有正式版本",
                        null, null, null);
                }
                final Result fallback = checkReleasePage(currentVersion);
                return fallback != null ? fallback : new Result(
                    State.ERROR,
                    "无法检查更新：当前网络无法访问 GitHub",
                    null, null, null);
            }
            if (statusCode < 200 || statusCode >= 300) {
                if (statusCode == 403 || statusCode == 429) {
                    final Result fallback = checkReleasePage(currentVersion);
                    if (fallback != null) return fallback;
                    return new Result(
                        State.ERROR,
                        "无法检查更新：GitHub 请求受限，请稍后再试",
                        null, null, null);
                }
                final Result fallback = checkReleasePage(currentVersion);
                if (fallback != null) return fallback;
                return new Result(
                    State.ERROR,
                    "无法检查更新：GitHub 服务暂时不可用（HTTP " +
                        statusCode + "）",
                    null, null, null);
            }

            final JSONObject release;
            try {
                release = new JSONObject(
                    new String(payload, StandardCharsets.UTF_8));
            } catch (Exception error) {
                return new Result(
                    State.ERROR,
                    "无法检查更新：GitHub 返回了无效数据",
                    null, null, null);
            }
            final String tag = release.optString("tag_name", "").trim();
            final int[] remoteVersion = parseVersion(RELEASE_VERSION, tag);
            final int[] localVersion = parseVersion(
                CURRENT_VERSION, currentVersion);
            if (remoteVersion == null || localVersion == null) {
                final Result fallback = checkReleasePage(currentVersion);
                return fallback != null ? fallback : new Result(
                    State.ERROR,
                    "无法检查更新：GitHub 返回了无效数据",
                    null, null, null);
            }
            if (release.optBoolean("draft") || release.optBoolean("prerelease")) {
                return new Result(
                    State.NO_RELEASE,
                    "GitHub 上暂时没有正式版本",
                    null, null, null);
            }

            final String releaseUrl = safeReleaseUrl(
                release.optString("html_url", ""));
            Asset bestAsset = selectAsset(release.optJSONArray("assets"));
            final int comparison = compareVersions(localVersion, remoteVersion);
            if (comparison < 0) {
                final String suffix = bestAsset == null
                    ? "，请前往发布页下载"
                    : "，可下载：" + bestAsset.name;
                return new Result(
                    State.AVAILABLE,
                    "发现新版本 " + tag + suffix,
                    releaseUrl,
                    bestAsset == null ? null : bestAsset.url,
                    bestAsset == null ? null : bestAsset.name);
            }
            if (comparison > 0) {
                return new Result(
                    State.UP_TO_DATE,
                    "当前版本 " + currentVersion +
                        " 比 GitHub 最新正式版 " + tag + " 更新",
                    releaseUrl, null, null);
            }
            return new Result(
                State.UP_TO_DATE,
                "已是最新版本：" + currentVersion,
                releaseUrl, null, null);
        } catch (Exception error) {
            final Result fallback = checkReleasePage(currentVersion);
            return fallback != null ? fallback : new Result(
                State.ERROR,
                "无法检查更新：当前网络无法访问 GitHub",
                null, null, null);
        } finally {
            if (connection != null) {
                connection.disconnect();
            }
        }
    }

    private static Result checkReleasePage(String currentVersion) {
        HttpURLConnection connection = null;
        try {
            final URL url = new URL(
                LATEST_RELEASE_PAGE + "?ts=" + System.currentTimeMillis());
            connection = (HttpURLConnection) url.openConnection();
            connection.setRequestMethod("GET");
            connection.setConnectTimeout(15000);
            connection.setReadTimeout(15000);
            connection.setInstanceFollowRedirects(false);
            connection.setUseCaches(false);
            connection.setRequestProperty("Accept", "text/html");
            connection.setRequestProperty("Cache-Control", "no-cache");
            connection.setRequestProperty("Pragma", "no-cache");
            connection.setRequestProperty("User-Agent", "OpenVPN/" + currentVersion);

            final int statusCode = connection.getResponseCode();
            if (statusCode < 300 || statusCode >= 400) return null;
            final String location = connection.getHeaderField("Location");
            if (location == null) return null;
            final String tag = releaseTag(new URL(url, location).toString());
            if (tag == null) return null;
            final int[] remoteVersion = parseVersion(RELEASE_VERSION, tag);
            final int[] localVersion = parseVersion(
                CURRENT_VERSION, currentVersion);
            if (remoteVersion == null || localVersion == null) return null;

            final String releaseUrl =
                "https://github.com/flyu518/open-vpn/releases/tag/" + tag;
            final int comparison = compareVersions(localVersion, remoteVersion);
            if (comparison < 0) {
                return new Result(
                    State.AVAILABLE,
                    "发现新版本 " + tag + "，请前往发布页下载",
                    releaseUrl, null, null);
            }
            if (comparison > 0) {
                return new Result(
                    State.UP_TO_DATE,
                    "当前版本 " + currentVersion +
                        " 比 GitHub 最新正式版 " + tag + " 更新",
                    releaseUrl, null, null);
            }
            return new Result(
                State.UP_TO_DATE,
                "已是最新版本：" + currentVersion,
                releaseUrl, null, null);
        } catch (Exception error) {
            return null;
        } finally {
            if (connection != null) {
                connection.disconnect();
            }
        }
    }

    private static String releaseTag(String value) {
        try {
            final URL url = new URL(value);
            if (!"https".equalsIgnoreCase(url.getProtocol()) ||
                !"github.com".equalsIgnoreCase(url.getHost()) ||
                url.getUserInfo() != null ||
                (url.getPort() != -1 && url.getPort() != 443)) {
                return null;
            }
            final String prefix = "/flyu518/open-vpn/releases/tag/";
            final String path = url.getPath();
            if (!path.startsWith(prefix)) return null;
            final String tag = URLDecoder.decode(
                path.substring(prefix.length()), "UTF-8");
            return tag.isEmpty() || tag.contains("/") ? null : tag;
        } catch (Exception error) {
            return null;
        }
    }

    private static byte[] readLimited(InputStream input, int maximum)
        throws Exception {
        if (input == null) {
            return new byte[0];
        }
        try (InputStream source = input;
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            final byte[] buffer = new byte[8192];
            int total = 0;
            int count;
            while ((count = source.read(buffer)) != -1) {
                total += count;
                if (total > maximum) {
                    throw new IllegalArgumentException("发布数据过大");
                }
                output.write(buffer, 0, count);
            }
            return output.toByteArray();
        }
    }

    private static boolean isGitHubNotFound(byte[] payload) {
        try {
            final JSONObject response = new JSONObject(
                new String(payload, StandardCharsets.UTF_8));
            return "Not Found".equalsIgnoreCase(
                response.optString("message", "").trim());
        } catch (Exception error) {
            return false;
        }
    }

    private static Asset selectAsset(JSONArray assets) {
        if (assets == null) return null;
        Asset best = null;
        int bestScore = -1;
        for (int index = 0; index < assets.length(); index++) {
            final JSONObject asset = assets.optJSONObject(index);
            if (asset == null) continue;
            final String name = asset.optString("name", "");
            final String downloadUrl = asset.optString(
                "browser_download_url", "");
            final String digest = asset.optString("digest", "");
            final double size = asset.optDouble("size", -1);
            final String lowerName = name.toLowerCase(Locale.US);
            if (!lowerName.endsWith(".apk") ||
                !isSafeAssetName(name) ||
                !SHA256_DIGEST.matcher(digest).matches() ||
                !isSafeReleaseUrl(downloadUrl, true) ||
                !Double.isFinite(size) || size <= 0 ||
                size > MAX_ASSET_BYTES || Math.floor(size) != size) {
                continue;
            }
            if (lowerName.contains("x86") ||
                lowerName.contains("x64") ||
                lowerName.contains("amd64")) {
                continue;
            }
            int score = 0;
            if (lowerName.contains("android")) score += 2;
            if (lowerName.contains("arm64") ||
                lowerName.contains("aarch64")) {
                score += 4;
            }
            if (lowerName.contains("universal")) score += 3;
            if (score > bestScore) {
                bestScore = score;
                best = new Asset(name, downloadUrl);
            }
        }
        return best;
    }

    private static boolean isSafeAssetName(String name) {
        if (name.isEmpty() || name.length() > 181 ||
            !Character.isLetterOrDigit(name.charAt(0))) {
            return false;
        }
        for (int index = 1; index < name.length(); index++) {
            final char value = name.charAt(index);
            if (!Character.isLetterOrDigit(value) &&
                value != '.' && value != '_' && value != '-') {
                return false;
            }
        }
        return true;
    }

    private static int[] parseVersion(Pattern pattern, String value) {
        final Matcher matcher = pattern.matcher(value);
        if (!matcher.matches()) return null;
        try {
            return new int[] {
                Integer.parseInt(matcher.group(1)),
                Integer.parseInt(matcher.group(2)),
                Integer.parseInt(matcher.group(3))
            };
        } catch (NumberFormatException error) {
            return null;
        }
    }

    private static int compareVersions(int[] left, int[] right) {
        for (int index = 0; index < 3; index++) {
            final int compared = Integer.compare(left[index], right[index]);
            if (compared != 0) return compared;
        }
        return 0;
    }

    private static String safeReleaseUrl(String value) {
        return isSafeReleaseUrl(value, false) ? value : RELEASES_URL;
    }

    private static boolean isSafeReleaseUrl(String value, boolean asset) {
        try {
            final URL url = new URL(value);
            if (!"https".equalsIgnoreCase(url.getProtocol()) ||
                !"github.com".equalsIgnoreCase(url.getHost()) ||
                url.getUserInfo() != null ||
                (url.getPort() != -1 && url.getPort() != 443)) {
                return false;
            }
            final String prefix = asset
                ? "/flyu518/open-vpn/releases/download/"
                : "/flyu518/open-vpn/releases";
            final String path = url.getPath();
            return path.startsWith(prefix) && !path.contains("/../");
        } catch (Exception error) {
            return false;
        }
    }

    private static final class Asset {
        final String name;
        final String url;

        Asset(String name, String url) {
            this.name = name;
            this.url = url;
        }
    }
}
