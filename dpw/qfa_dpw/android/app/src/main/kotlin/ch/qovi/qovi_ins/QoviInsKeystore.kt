// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER QoviInsKeystore.kt · 2026-11-30 · qovi_ins 0.1.0 (TLP.43)
// Coffre materiel Android (API 31 et plus) pour qovi_ins : une paire P-256 par
// alias dans l'AndroidKeyStore, NON EXPORTABLE, StrongBox si l'appareil l'a.
// A COPIER tel quel dans les sources Kotlin de l'app, puis dans
// MainActivity.configureFlutterEngine :
//     QoviInsKeystore.register(flutterEngine.dartExecutor.binaryMessenger)
// Cote Dart : ChannelVault((m, a) => const MethodChannel('qovi/ins').invokeMethod(m, a)).
// Methodes du canal 'qovi/ins' (arguments et resultats en base64url sans « = ») :
//   sdk                 -> Int (Build.VERSION.SDK_INT)
//   pub    {alias}      -> point public 65 octets, ou null
//   create {alias}      -> point public 65 octets (remplace l'ancienne paire)
//   sign   {alias, msg} -> signature ECDSA-SHA256 au format DER
//   ecdh   {alias, e}   -> coordonnee x brute (32 octets)
//   erase  {alias}      -> null
//   hw     {alias}      -> Boolean (cle dans du materiel securise)
package ch.qovi.qovi_ins

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.math.BigInteger
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import javax.crypto.KeyAgreement

object QoviInsKeystore {
    private const val KS = "AndroidKeyStore"
    private val ALIAS = Regex("^qins-[0-9a-f]{16}$")

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "qovi/ins").setMethodCallHandler { call, result ->
            try {
                if (call.method == "sdk") {
                    result.success(Build.VERSION.SDK_INT)
                    return@setMethodCallHandler
                }
                if (Build.VERSION.SDK_INT < 31) {
                    result.error("sdk", "Keystore ECDH indisponible avant Android 12", null)
                    return@setMethodCallHandler
                }
                val alias = call.argument<String>("alias") ?: ""
                if (!ALIAS.matches(alias)) {
                    result.error("alias", "alias invalide", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "pub" -> result.success(pub(alias))
                    "create" -> result.success(create(alias))
                    "sign" -> result.success(sign(alias, unb64u(call.argument<String>("msg") ?: "")))
                    "ecdh" -> result.success(ecdh(alias, unb64u(call.argument<String>("e") ?: "")))
                    "erase" -> { ks().deleteEntry(alias); result.success(null) }
                    "hw" -> result.success(hw(alias))
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                // Jamais de cle ni de donnee secrete dans le message.
                result.error("ins", e.javaClass.simpleName, null)
            }
        }
    }

    private fun ks(): KeyStore = KeyStore.getInstance(KS).apply { load(null) }

    private fun b64u(b: ByteArray): String =
        Base64.encodeToString(b, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)

    private fun unb64u(s: String): ByteArray = Base64.decode(s, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)

    private fun fix32(v: BigInteger): ByteArray {
        val b = v.toByteArray()
        return when {
            b.size == 32 -> b
            b.size > 32 -> b.copyOfRange(b.size - 32, b.size)
            else -> ByteArray(32 - b.size) + b
        }
    }

    private fun point65(k: ECPublicKey): ByteArray =
        byteArrayOf(4) + fix32(k.w.affineX) + fix32(k.w.affineY)

    private fun pubKey(alias: String): ECPublicKey? =
        ks().getCertificate(alias)?.publicKey as? ECPublicKey

    private fun privKey(alias: String): PrivateKey =
        ks().getKey(alias, null) as? PrivateKey ?: throw IllegalStateException("cle absente")

    private fun pub(alias: String): String? = pubKey(alias)?.let { b64u(point65(it)) }

    private fun spec(alias: String, strongBox: Boolean): KeyGenParameterSpec =
        KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_AGREE_KEY)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setIsStrongBoxBacked(strongBox)
            .build()

    private fun create(alias: String): String {
        ks().deleteEntry(alias)
        val g = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, KS)
        val kp = try {
            g.initialize(spec(alias, true))
            g.generateKeyPair()
        } catch (e: Exception) {
            // Pas de StrongBox (ou ECDH refuse en StrongBox) : TEE.
            ks().deleteEntry(alias)
            g.initialize(spec(alias, false))
            g.generateKeyPair()
        }
        return b64u(point65(kp.public as ECPublicKey))
    }

    private fun sign(alias: String, msg: ByteArray): String {
        val s = Signature.getInstance("SHA256withECDSA")
        s.initSign(privKey(alias))
        s.update(msg)
        return b64u(s.sign())
    }

    private fun ecdh(alias: String, e65: ByteArray): String {
        if (e65.size != 65 || e65[0] != 4.toByte()) throw IllegalArgumentException("point")
        val mine = pubKey(alias) ?: throw IllegalStateException("cle absente")
        val x = BigInteger(1, e65.copyOfRange(1, 33))
        val y = BigInteger(1, e65.copyOfRange(33, 65))
        val other = KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(ECPoint(x, y), mine.params))
        val a = KeyAgreement.getInstance("ECDH", KS)
        a.init(privKey(alias))
        a.doPhase(other, true)
        return b64u(a.generateSecret())
    }

    private fun hw(alias: String): Boolean {
        val k = privKey(alias)
        val f = KeyFactory.getInstance(k.algorithm, KS)
        val info = f.getKeySpec(k, KeyInfo::class.java)
        return if (Build.VERSION.SDK_INT >= 31) {
            info.securityLevel == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT ||
                info.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
        } else {
            @Suppress("DEPRECATION")
            info.isInsideSecureHardware
        }
    }
}
