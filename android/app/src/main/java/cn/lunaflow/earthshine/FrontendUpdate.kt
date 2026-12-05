package cn.lunaflow.earthshine

import org.json.JSONException
import org.json.JSONObject

/**
 * The contract for running the latest published frontend rather than only
 * the APK's own. `current.json`, an asset of the `update-channel` GitHub
 * release, names the selected Browser release, a Desktop release (`0.2.52`)
 * or a console-only one (`browser-3.1`); the two kinds share no order, so the
 * shell follows whichever the channel selects, rollbacks included. Pure, so
 * unit tests cover it without a device.
 */
internal object FrontendUpdate {
    private const val RELEASES = "https://github.com/Luna-Flow/earthshine/releases"

    const val CURRENT_URL = "$RELEASES/download/update-channel/current.json"

    /** The bundle's declaration of the oldest APK release whose shell it works with. */
    const val REQUIREMENT = "android.json"

    /** One tag segment, as the release workflows name Browser releases. */
    private val releasePattern = Regex("[A-Za-z0-9][A-Za-z0-9._-]*")

    private val sha256Pattern = Regex("[0-9a-f]{64}")

    /** The server answered with a release pointer that cannot be used. */
    class MalformedRelease(message: String) : Exception(message)

    /**
     * The selected release and its archive's SHA-256. A pointer without a
     * digest is never followed to its archive: nothing else authenticates it.
     */
    data class Current(val release: String, val sha256: String?)

    fun currentRelease(json: String): Current {
        val root = try {
            JSONObject(json)
        } catch (e: JSONException) {
            throw MalformedRelease("the current release is not valid JSON")
        }
        val release = root.optString("version")
        if (!releasePattern.matches(release)) throw MalformedRelease("the current release has no valid version")
        val sha256 = when (val digest = root.opt("sha256")) {
            null, JSONObject.NULL -> null
            is String -> digest.takeIf { sha256Pattern.matches(it) }
                ?: throw MalformedRelease("the current release has no valid sha256")
            else -> throw MalformedRelease("the current release has no valid sha256")
        }
        return Current(release, sha256)
    }

    /** The archive attached to the GitHub release tagged `v<release>`. */
    fun archiveUrl(release: String): String =
        "$RELEASES/download/v$release/Earthshine.browser.tar.gz"

    /**
     * Whether a bundle declaring [requirement] runs on the shell of APK
     * release [shell]. A bundle without a valid declaration predates frontend
     * updates and is never adopted.
     */
    fun admits(requirement: String?, shell: String): Boolean {
        val minimum = try {
            requirement?.let { JSONObject(it).optString("min_android_version") }
        } catch (e: JSONException) {
            null
        } ?: return false
        if (AppUpdate.parseVersion(minimum) == null || AppUpdate.parseVersion(shell) == null) return false
        return !AppUpdate.isNewer(minimum, shell)
    }
}
