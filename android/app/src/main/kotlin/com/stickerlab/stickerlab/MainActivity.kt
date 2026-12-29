package com.stickerlab.stickerlab

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.moduleinstall.InstallStatusListener
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import com.google.mlkit.vision.segmentation.subject.SubjectSegmentation
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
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

    /**
     * Quita el fondo con ML Kit (todo en el teléfono) y guarda un PNG transparente
     * del mismo tamaño. Si el detector todavía no está en el teléfono, primero lo
     * descarga con Google Play y espera a que termine.
     */
    private fun removeBackground(path: String, out: String, result: MethodChannel.Result) {
        val bitmap = BitmapFactory.decodeFile(path)
        if (bitmap == null) {
            result.error("read", "No se pudo abrir la imagen", null)
            return
        }
        // Sin servicios de Google (Huawei, teléfonos sin Play Store) el detector de
        // objetos no se puede descargar: se usa el de personas, que viene dentro
        // de la app. Si no encuentra a nadie, la app sigue con GrabCut.
        val gms = try {
            GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(this)
        } catch (e: Exception) {
            ConnectionResult.SERVICE_MISSING
        }
        if (gms != ConnectionResult.SUCCESS) {
            selfieCutout(bitmap, out, result)
            return
        }
        val options = SubjectSegmenterOptions.Builder().enableForegroundBitmap().build()
        val segmenter = SubjectSegmentation.getClient(options)
        val done = AtomicBoolean(false)
        fun fail(code: String, msg: String?) {
            if (done.compareAndSet(false, true)) {
                segmenter.close()
                runOnUiThread { result.error(code, msg, null) }
            }
        }
        fun succeed(value: String) {
            if (done.compareAndSet(false, true)) {
                segmenter.close()
                runOnUiThread { result.success(value) }
            }
        }

        fun segment() {
            segmenter.process(InputImage.fromBitmap(bitmap, 0))
                .addOnSuccessListener { r ->
                    val fg = r.foregroundBitmap
                    if (fg == null) {
                        fail("empty", null)
                        return@addOnSuccessListener
                    }
                    Thread {
                        try {
                            val sized = if (fg.width != bitmap.width || fg.height != bitmap.height) {
                                Bitmap.createScaledBitmap(fg, bitmap.width, bitmap.height, true)
                            } else fg
                            FileOutputStream(File(out)).use { sized.compress(Bitmap.CompressFormat.PNG, 100, it) }
                            succeed(out)
                        } catch (e: Exception) {
                            fail("write", e.message)
                        }
                    }.start()
                }
                .addOnFailureListener { e ->
                    val code = if (e is MlKitException && e.errorCode == MlKitException.UNAVAILABLE) "downloading" else "failed"
                    fail(code, describe(e))
                }
        }

        val modules = ModuleInstall.getClient(this)
        modules.areModulesAvailable(segmenter)
            .addOnSuccessListener { available ->
                if (available.areModulesAvailable()) {
                    segment()
                    return@addOnSuccessListener
                }
                // Descarga el detector y sigue cuando termine.
                lateinit var listener: InstallStatusListener
                listener = InstallStatusListener { update ->
                    when (update.installState) {
                        ModuleInstallStatusUpdate.InstallState.STATE_COMPLETED -> {
                            modules.unregisterListener(listener)
                            segment()
                        }
                        ModuleInstallStatusUpdate.InstallState.STATE_FAILED,
                        ModuleInstallStatusUpdate.InstallState.STATE_CANCELED -> {
                            modules.unregisterListener(listener)
                            fail("install_failed", "Google Play no pudo descargar el detector (código ${update.errorCode})")
                        }
                        else -> {}
                    }
                }
                val request = ModuleInstallRequest.newBuilder().addApi(segmenter).setListener(listener).build()
                modules.installModules(request)
                    .addOnSuccessListener { r ->
                        if (r.areModulesAlreadyInstalled()) {
                            modules.unregisterListener(listener)
                            segment()
                        }
                    }
                    .addOnFailureListener { e -> fail("install_failed", describe(e)) }
            }
            // Si no se puede preguntar (Play services viejo), intentamos directo.
            .addOnFailureListener { segment() }
    }

    /** Recorte de personas con el modelo que viene dentro de la app (no necesita Google Play). */
    private fun selfieCutout(bitmap: Bitmap, out: String, result: MethodChannel.Result) {
        val options = SelfieSegmenterOptions.Builder()
            .setDetectorMode(SelfieSegmenterOptions.SINGLE_IMAGE_MODE)
            .enableRawSizeMask()
            .build()
        val segmenter = Segmentation.getClient(options)
        segmenter.process(InputImage.fromBitmap(bitmap, 0))
            .addOnSuccessListener { mask ->
                Thread {
                    try {
                        val mw = mask.width
                        val mh = mask.height
                        val buf = mask.buffer
                        buf.rewind()
                        val conf = FloatArray(mw * mh)
                        buf.order(ByteOrder.nativeOrder()).asFloatBuffer().get(conf)
                        val src = if (bitmap.width == mw && bitmap.height == mh) bitmap
                            else Bitmap.createScaledBitmap(bitmap, mw, mh, true)
                        val px = IntArray(mw * mh)
                        src.getPixels(px, 0, mw, 0, 0, mw, mh)
                        var on = 0
                        for (i in px.indices) {
                            val a = (((conf[i] - 0.35f) / 0.3f).coerceIn(0f, 1f) * 255).toInt()
                            if (a > 127) on++
                            px[i] = (a shl 24) or (px[i] and 0x00FFFFFF)
                        }
                        segmenter.close()
                        if (on < px.size / 100) {
                            runOnUiThread { result.error("empty", null, null) }
                            return@Thread
                        }
                        val cut = Bitmap.createBitmap(px, mw, mh, Bitmap.Config.ARGB_8888)
                        val sized = if (mw != bitmap.width || mh != bitmap.height)
                            Bitmap.createScaledBitmap(cut, bitmap.width, bitmap.height, true) else cut
                        FileOutputStream(File(out)).use { sized.compress(Bitmap.CompressFormat.PNG, 100, it) }
                        runOnUiThread { result.success(out) }
                    } catch (e: Exception) {
                        segmenter.close()
                        runOnUiThread { result.error("write", e.message, null) }
                    }
                }.start()
            }
            .addOnFailureListener { e ->
                segmenter.close()
                result.error("failed", e.message, null)
            }
    }

    private fun describe(e: Exception): String {
        val code = when (e) {
            is MlKitException -> " (ML Kit ${e.errorCode})"
            is ApiException -> " (Play ${e.statusCode})"
            else -> ""
        }
        return (e.message ?: e.javaClass.simpleName) + code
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
