// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER ins_protege.dart · 2026-11-30 · qovi_ins 0.2.0 (DpW lot 34)
// Stockage protege par le systeme, pour SoftVault de niveau « systeme » :
//   ProtegeStore : enveloppe un InsStore ; chaque valeur est chiffree par une
//                  fonction du systeme avant d'etre ecrite, dechiffree a la
//                  lecture. Une valeur non protegee (ou illisible) est vue
//                  comme ABSENTE : la cle sera recreee et reenregistree, jamais
//                  lue en clair par erreur.
//   DpapiStore   : Windows. CryptProtectData / CryptUnprotectData (crypt32)
//                  par dart:ffi, sans paquet tiers : la valeur n'est lisible
//                  que par le meme compte Windows sur le meme poste.
// SECURITE : les tampons en clair sont remis a zero avant d'etre liberes ; rien
// n'est journalise.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'ins_crypto.dart';
import 'ins_vault.dart';

/// Valeurs protegees par [protege] / [libere] (octets -> octets).
class ProtegeStore implements InsStore {
  ProtegeStore(this.inner, this.protege, this.libere, {this.prefixe = 'p1:'});

  final InsStore inner;
  final Uint8List Function(Uint8List clair) protege;
  final Uint8List Function(Uint8List chiffre) libere;
  final String prefixe;

  @override
  Future<String?> get(String k) async {
    final v = await inner.get(k);
    if (v == null || !v.startsWith(prefixe)) return null;
    try {
      final clr = libere(InsCrypto.unb64u(v.substring(prefixe.length)));
      try {
        return utf8.decode(clr);
      } finally {
        clr.fillRange(0, clr.length, 0);
      }
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> set(String k, String? v) async {
    if (v == null) return inner.set(k, null);
    final clr = Uint8List.fromList(utf8.encode(v));
    try {
      await inner.set(k, prefixe + InsCrypto.b64u(protege(clr)));
    } finally {
      clr.fillRange(0, clr.length, 0);
    }
  }
}

/// Windows : fichier JSON du dossier de l'app, valeurs chiffrees par DPAPI
/// (compte de l'utilisateur). Niveau « systeme ».
InsStore dpapiStore(String dir) => ProtegeStore(FileInsStore(dir), Dpapi.protege, Dpapi.libere, prefixe: 'dpapi1:');

// ── DPAPI par dart:ffi ──────────────────────────────────────────────────
final class _Blob extends Struct {
  @Uint32()
  external int cb;
  external Pointer<Uint8> pb;
}

typedef _ProtC = Int32 Function(Pointer<_Blob> dIn, Pointer<Uint16> descr, Pointer<_Blob> entropy,
    Pointer<Void> reserved, Pointer<Void> prompt, Uint32 flags, Pointer<_Blob> dOut);
typedef _ProtD = int Function(Pointer<_Blob> dIn, Pointer<Uint16> descr, Pointer<_Blob> entropy,
    Pointer<Void> reserved, Pointer<Void> prompt, int flags, Pointer<_Blob> dOut);
typedef _UnprotC = Int32 Function(Pointer<_Blob> dIn, Pointer<Pointer<Uint16>> descr, Pointer<_Blob> entropy,
    Pointer<Void> reserved, Pointer<Void> prompt, Uint32 flags, Pointer<_Blob> dOut);
typedef _UnprotD = int Function(Pointer<_Blob> dIn, Pointer<Pointer<Uint16>> descr, Pointer<_Blob> entropy,
    Pointer<Void> reserved, Pointer<Void> prompt, int flags, Pointer<_Blob> dOut);
typedef _AllocC = Pointer<Void> Function(Uint32 flags, IntPtr bytes);
typedef _AllocD = Pointer<Void> Function(int flags, int bytes);
typedef _FreeC = Pointer<Void> Function(Pointer<Void> p);
typedef _FreeD = Pointer<Void> Function(Pointer<Void> p);

class Dpapi {
  Dpapi._();

  static const int _lptr = 0x0040; // LMEM_FIXED | LMEM_ZEROINIT
  static const int _uiForbidden = 0x1; // CRYPTPROTECT_UI_FORBIDDEN

  /// Separation de domaine (pas un secret) : une valeur DPAPI d'une autre app
  /// du meme compte ne se dechiffre pas ici par hasard.
  static final Uint8List _entropie = Uint8List.fromList(utf8.encode('qovi_ins-dpapi-1'));

  static DynamicLibrary? _c32, _k32;
  static _ProtD? _prot;
  static _UnprotD? _unprot;
  static _AllocD? _alloc;
  static _FreeD? _free;

  static void _charge() {
    if (_prot != null) return;
    if (!Platform.isWindows) throw UnsupportedError('DPAPI : Windows seulement');
    _c32 = DynamicLibrary.open('crypt32.dll');
    _k32 = DynamicLibrary.open('kernel32.dll');
    _prot = _c32!.lookupFunction<_ProtC, _ProtD>('CryptProtectData');
    _unprot = _c32!.lookupFunction<_UnprotC, _UnprotD>('CryptUnprotectData');
    _alloc = _k32!.lookupFunction<_AllocC, _AllocD>('LocalAlloc');
    _free = _k32!.lookupFunction<_FreeC, _FreeD>('LocalFree');
  }

  static Pointer<T> _mem<T extends NativeType>(int n) {
    final p = _alloc!(_lptr, n < 1 ? 1 : n);
    if (p == nullptr) throw StateError('memoire');
    return p.cast<T>();
  }

  static void _zeroFree(Pointer<Uint8> p, int n) {
    if (p == nullptr) return;
    p.asTypedList(n).fillRange(0, n, 0);
    _free!(p.cast());
  }

  static Pointer<_Blob> _blob(Uint8List b) {
    final bl = _mem<_Blob>(sizeOf<_Blob>());
    final d = _mem<Uint8>(b.length);
    d.asTypedList(b.length).setAll(0, b);
    bl.ref
      ..cb = b.length
      ..pb = d;
    return bl;
  }

  static void _blobFree(Pointer<_Blob> bl) {
    if (bl == nullptr) return;
    _zeroFree(bl.ref.pb, bl.ref.cb);
    _free!(bl.cast());
  }

  static Uint8List protege(Uint8List clair) => _appel(clair, true);

  static Uint8List libere(Uint8List chiffre) => _appel(chiffre, false);

  static Uint8List _appel(Uint8List data, bool chiffre) {
    _charge();
    final dIn = _blob(data);
    final ent = _blob(_entropie);
    final dOut = _mem<_Blob>(sizeOf<_Blob>());
    try {
      final ok = chiffre
          ? _prot!(dIn, nullptr, ent, nullptr, nullptr, _uiForbidden, dOut)
          : _unprot!(dIn, nullptr, ent, nullptr, nullptr, _uiForbidden, dOut);
      if (ok == 0) throw StateError(chiffre ? 'DPAPI : chiffrement refuse' : 'DPAPI : dechiffrement refuse');
      final n = dOut.ref.cb;
      final out = Uint8List.fromList(dOut.ref.pb.asTypedList(n));
      _zeroFree(dOut.ref.pb, n); // tampon rendu par DPAPI : LocalFree
      return out;
    } finally {
      _blobFree(dIn);
      _blobFree(ent);
      _free!(dOut.cast());
    }
  }
}
