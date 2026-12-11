package com.stickerlab.stickerlab

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.subject.SubjectSegmentation
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions
import java.io.File
import java.io.FileOutputStream
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "stickerlab/whatsapp"
        private const val ADD_PACK_REQUEST = 200
        private val WHATSAPP_PACKAGES = listOf("com.whatsapp", "com.whatsapp.w4b")
    }

    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "isWhatsAppInstalled" -> result.success(installedWhatsApp() != null)
                "isPackAdded" -> {
                    val id = call.argument<String>("identifier") ?: ""
                    result.success(isPackAdded(id))
                }
                "notifyChanged" -> {
                    val id = call.argument<String>("identifier") ?: ""
                    val authority = StickerContentProvider.authorityFor(packageName)
                    contentResolver.notifyChange(Uri.parse("content://$authority/metadata"), null)
                    contentResolver.notifyChange(Uri.parse("content://$authority/metadata/$id"), null)
                    contentResolver.notifyChange(Uri.parse("content://$authority/stickers/$id"), null)
                    result.success(null)
                }
                "addPack" -> {
                    val id = call.argument<String>("identifier") ?: ""
                    val name = call.argument<String>("name") ?: ""
                    addPack(id, name, result)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stickerlab/tools").setMethodCallHandler { call, result ->
            when (call.method) {
                "openUrl" -> {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url") ?: "")))
                        result.success(null)
                    } catch (e: ActivityNotFoundException) {
                        result.error("no_browser", e.message, null)
                    }
                }
                "removeBackground" -> removeBackground(
                    call.argument<String>("path") ?: "",
                    call.argument<String>("out") ?: "",
                    result,
                )
                else -> result.notImplemented()
            }
        }
    }

    /** Quita el fondo con ML Kit (todo en el teléfono) y guarda un PNG transparente del mismo tamaño. */
    private fun removeBackground(path: String, out: String, result: MethodChannel.Result) {
        val bitmap = BitmapFactory.decodeFile(path)
        if (bitmap == null) {
            result.error("read", "No se pudo abrir la imagen", null)
            return
        }
        val options = SubjectSegmenterOptions.Builder().enableForegroundBitmap().build()
        val segmenter = SubjectSegmentation.getClient(options)
        segmenter.process(InputImage.fromBitmap(bitmap, 0))
            .addOnSuccessListener { r ->
                val fg = r.foregroundBitmap
                if (fg == null) {
                    result.error("empty", null, null)
                    segmenter.close()
                    return@addOnSuccessListener
                }
                Thread {
                    try {
                        val sized = if (fg.width != bitmap.width || fg.height != bitmap.height) {
                            Bitmap.createScaledBitmap(fg, bitmap.width, bitmap.height, true)
                        } else fg
                        FileOutputStream(File(out)).use { sized.compress(Bitmap.CompressFormat.PNG, 100, it) }
                        runOnUiThread { result.success(out) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("write", e.message, null) }
                    } finally {
                        segmenter.close()
                    }
                }.start()
            }
            .addOnFailureListener { e ->
                segmenter.close()
                val downloading = e is MlKitException && e.errorCode == MlKitException.UNAVAILABLE
                result.error(if (downloading) "downloading" else "failed", e.message, null)
            }
    }

    private fun installedWhatsApp(): String? = WHATSAPP_PACKAGES.firstOrNull {
        try {
            packageManager.getPackageInfo(it, 0)
            true
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }
    }

    /** Pregunta a WhatsApp (y WhatsApp Business) si el paquete ya fue agregado. */
    private fun isPackAdded(identifier: String): Boolean {
        val authority = StickerContentProvider.authorityFor(packageName)
        for (pkg in WHATSAPP_PACKAGES) {
            try {
                val uri = Uri.Builder().scheme("content")
                    .authority("$pkg.provider.sticker_whitelist_check")
                    .appendPath("is_whitelisted")
                    .appendQueryParameter("authority", authority)
                    .appendQueryParameter("identifier", identifier)
                    .build()
                contentResolver.query(uri, null, null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val idx = c.getColumnIndex("result")
                        if (idx >= 0 && c.getInt(idx) == 1) return true
                    }
                }
            } catch (e: Exception) {
                // WhatsApp no instalado o versión vieja: seguimos.
            }
        }
        return false
    }

    private fun addPack(identifier: String, name: String, result: MethodChannel.Result) {
        val pkg = installedWhatsApp()
        if (pkg == null) {
            result.success("not_installed")
            return
        }
        if (pendingResult != null) {
            result.error("busy", "Ya hay un envío en curso", null)
            return
        }
        // Avisamos a WhatsApp que los datos cambiaron, por si ya tenía el paquete en caché.
        contentResolver.notifyChange(Uri.parse("content://${StickerContentProvider.authorityFor(packageName)}/metadata"), null)

        val intent = Intent("com.whatsapp.intent.action.ENABLE_STICKER_PACK").apply {
            putExtra("sticker_pack_id", identifier)
            putExtra("sticker_pack_authority", StickerContentProvider.authorityFor(packageName))
            putExtra("sticker_pack_name", name)
            setPackage(pkg)
        }
        try {
            pendingResult = result
            startActivityForResult(intent, ADD_PACK_REQUEST)
        } catch (e: ActivityNotFoundException) {
            pendingResult = null
            result.success("not_installed")
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != ADD_PACK_REQUEST) return
        val r = pendingResult ?: return
        pendingResult = null
        when {
            resultCode == Activity.RESULT_OK -> r.success("added")
            data?.getStringExtra("validation_error") != null -> r.success("error:" + data!!.getStringExtra("validation_error"))
            else -> r.success("cancelled")
        }
    }
}
