package com.stickerlab.stickerlab

import android.content.ContentProvider
import android.content.ContentValues
import android.content.UriMatcher
import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException

/**
 * Entrega a WhatsApp los paquetes guardados por la app (library.json en
 * filesDir/stickerlab, el mismo lugar que usa getApplicationSupportDirectory()
 * en Dart). Sigue el contrato del ejemplo oficial de WhatsApp.
 */
class StickerContentProvider : ContentProvider() {

    companion object {
        private const val METADATA = 1
        private const val METADATA_SINGLE = 2
        private const val STICKERS = 3
        private const val ASSET = 4
        private const val MIN_STICKERS = 3

        fun authorityFor(packageName: String) = "$packageName.stickercontentprovider"
    }

    private lateinit var matcher: UriMatcher
    private lateinit var authority: String

    override fun onCreate(): Boolean {
        authority = authorityFor(context!!.packageName)
        matcher = UriMatcher(UriMatcher.NO_MATCH).apply {
            addURI(authority, "metadata", METADATA)
            addURI(authority, "metadata/*", METADATA_SINGLE)
            addURI(authority, "stickers/*", STICKERS)
            addURI(authority, "stickers_asset/*/*", ASSET)
        }
        return true
    }

    private fun root(): File = File(context!!.filesDir, "stickerlab")

    /** Solo paquetes válidos para WhatsApp: 3 o más stickers y con ícono. */
    private fun packs(): List<JSONObject> {
        val file = File(root(), "library.json")
        if (!file.exists()) return emptyList()
        return try {
            val arr = JSONObject(file.readText()).optJSONArray("packs") ?: JSONArray()
            (0 until arr.length()).map { arr.getJSONObject(it) }.filter {
                (it.optJSONArray("stickers")?.length() ?: 0) >= MIN_STICKERS && !it.isNull("tray")
            }
        } catch (e: Exception) {
            emptyList()
        }
    }

    private fun packCursor(list: List<JSONObject>): Cursor {
        val c = MatrixCursor(
            arrayOf(
                "sticker_pack_identifier",
                "sticker_pack_name",
                "sticker_pack_publisher",
                "sticker_pack_icon",
                "android_play_store_link",
                "ios_app_download_link",
                "sticker_pack_publisher_email",
                "sticker_pack_publisher_website",
                "sticker_pack_privacy_policy_website",
                "sticker_pack_license_agreement_website",
                "image_data_version",
                "whatsapp_will_not_cache_stickers",
                "animated_sticker_pack",
            )
        )
        for (p in list) {
            val publisher = p.optString("publisher").ifBlank { "StickerLab" }
            c.addRow(
                arrayOf<Any>(
                    p.getString("id"),
                    p.getString("name"),
                    publisher,
                    p.getString("tray"),
                    "",
                    "",
                    "",
                    "",
                    "",
                    "",
                    p.optInt("imageDataVersion", 1).toString(),
                    0,
                    1, // todos los stickers de la app son animados
                )
            )
        }
        c.setNotificationUri(context!!.contentResolver, Uri.parse("content://$authority/metadata"))
        return c
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? {
        return when (matcher.match(uri)) {
            METADATA -> packCursor(packs())
            METADATA_SINGLE -> packCursor(packs().filter { it.getString("id") == uri.lastPathSegment })
            STICKERS -> {
                val c = MatrixCursor(arrayOf("sticker_file_name", "sticker_emoji", "sticker_accessibility_text", "sticker_sound_file_name"))
                val pack = packs().firstOrNull { it.getString("id") == uri.lastPathSegment }
                val stickers = pack?.optJSONArray("stickers") ?: JSONArray()
                for (i in 0 until stickers.length()) {
                    val s = stickers.getJSONObject(i)
                    val emojis = s.optJSONArray("emojis") ?: JSONArray()
                    val emojiList = (0 until emojis.length()).map { emojis.getString(it) }
                    // Sonido opcional (WhatsApp 2.26.48.10+). Vacío = sin sonido; solo si el archivo existe,
                    // porque un sonido que no se puede leer hace que WhatsApp rechace el paquete.
                    val sound = s.optString("waSound").takeIf { it.isNotBlank() && it != "null" && File(root(), "packs/${uri.lastPathSegment}/$it").exists() } ?: ""
                    c.addRow(arrayOf<Any>(s.getString("file"), emojiList.joinToString(","), "Sticker ${emojiList.joinToString(" ")}", sound))
                }
                c.setNotificationUri(context!!.contentResolver, uri)
                c
            }
            else -> throw IllegalArgumentException("URI desconocida: $uri")
        }
    }

    override fun openAssetFile(uri: Uri, mode: String): AssetFileDescriptor? {
        if (matcher.match(uri) != ASSET) throw FileNotFoundException(uri.toString())
        val segments = uri.pathSegments
        if (segments.size != 3) throw FileNotFoundException(uri.toString())
        val packId = segments[1]
        val name = segments[2]
        if (packId.contains("..") || packId.contains("/") || name.contains("..") || name.contains("/")) {
            throw FileNotFoundException(uri.toString())
        }
        val file = File(root(), "packs/$packId/$name")
        if (!file.exists()) throw FileNotFoundException(uri.toString())
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        return AssetFileDescriptor(pfd, 0, AssetFileDescriptor.UNKNOWN_LENGTH)
    }

    override fun getType(uri: Uri): String? = when (matcher.match(uri)) {
        METADATA -> "vnd.android.cursor.dir/vnd.$authority.metadata"
        METADATA_SINGLE -> "vnd.android.cursor.item/vnd.$authority.metadata"
        STICKERS -> "vnd.android.cursor.dir/vnd.$authority.stickers"
        ASSET -> when {
            uri.lastPathSegment?.endsWith(".png") == true -> "image/png"
            uri.lastPathSegment?.endsWith(".opus") == true -> "audio/ogg"
            uri.lastPathSegment?.endsWith(".m4a") == true -> "audio/mp4"
            else -> "image/webp"
        }
        else -> null
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()
}
