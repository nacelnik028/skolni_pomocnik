/// Dart FFI vazba na nativní knihovnu `planovac_llm` (native/planovac_llm.cpp).
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _LoadC = Int32 Function(Pointer<Utf8>, Int32, Int32);
typedef _LoadDart = int Function(Pointer<Utf8>, int, int);
typedef _GenC = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>, Int32);
typedef _GenDart = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>, int);
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeDart = void Function(Pointer<Utf8>);
typedef _VoidC = Void Function();
typedef _VoidDart = void Function();
typedef _ErrC = Pointer<Utf8> Function();
typedef _SaveC = Int32 Function(Pointer<Utf8>, Int32);
typedef _SaveDart = int Function(Pointer<Utf8>, int);
typedef _PrefixC = Int32 Function(Pointer<Utf8>);
typedef _PrefixDart = int Function(Pointer<Utf8>);
typedef _LoadStateC = Int32 Function(Pointer<Utf8>);
typedef _LoadStateDart = int Function(Pointer<Utf8>);

class LlamaNative {
  final _LoadDart _load;
  final _GenDart _generate;
  final _FreeDart _free;
  final _VoidDart _unload;
  final Pointer<Utf8> Function() _lastError;
  final _SaveDart _saveState;
  final _LoadStateDart _loadState;
  final _PrefixDart _setPrefix;

  LlamaNative._(DynamicLibrary lib)
      : _load = lib.lookupFunction<_LoadC, _LoadDart>('pl_load'),
        _generate = lib.lookupFunction<_GenC, _GenDart>('pl_generate'),
        _free = lib.lookupFunction<_FreeC, _FreeDart>('pl_free_string'),
        _unload = lib.lookupFunction<_VoidC, _VoidDart>('pl_unload'),
        _lastError = lib.lookupFunction<_ErrC, _ErrC>('pl_last_error'),
        _saveState = lib.lookupFunction<_SaveC, _SaveDart>('pl_save_state'),
        _loadState =
            lib.lookupFunction<_LoadStateC, _LoadStateDart>('pl_load_state'),
        _setPrefix = lib.lookupFunction<_PrefixC, _PrefixDart>('pl_set_prefix');

  static DynamicLibrary _open() {
    if (Platform.isAndroid) return DynamicLibrary.open('libplanovac_llm.so');
    if (Platform.isWindows) return DynamicLibrary.open('planovac_llm.dll');
    if (Platform.isLinux) return DynamicLibrary.open('libplanovac_llm.so');
    if (Platform.isMacOS) return DynamicLibrary.open('libplanovac_llm.dylib');
    throw UnsupportedError('Platforma nepodporuje lokální model.');
  }

  factory LlamaNative.open() => LlamaNative._(_open());

  String get lastError => _lastError().toDartString();

  void load(String modelPath, {int nCtx = 3072, int threads = 4}) {
    final p = modelPath.toNativeUtf8();
    try {
      final rc = _load(p, nCtx, threads);
      if (rc != 0) throw StateError(lastError);
    } finally {
      malloc.free(p);
    }
  }

  String generate(String prompt, String grammar, {int maxTokens = 512}) {
    final p = prompt.toNativeUtf8();
    final g = grammar.toNativeUtf8();
    try {
      final out = _generate(p, g, maxTokens);
      if (out == nullptr) throw StateError(lastError);
      try {
        return out.toDartString();
      } finally {
        _free(out);
      }
    } finally {
      malloc.free(p);
      malloc.free(g);
    }
  }

  /// Zpracuje neměnný začátek promptu, další dotazy na něj navážou.
  void setPrefix(String prefix) {
    final p = prefix.toNativeUtf8();
    try {
      if (_setPrefix(p) != 0) throw StateError(lastError);
    } finally {
      malloc.free(p);
    }
  }

  /// Uloží KV cache, pokud poslední prompt přepočítal aspoň [minNew] tokenů.
  /// Vrací true, když se uložilo.
  bool saveState(String path, {int minNew = 0}) {
    final p = path.toNativeUtf8();
    try {
      final rc = _saveState(p, minNew);
      if (rc < 0) throw StateError(lastError);
      return rc == 1;
    } finally {
      malloc.free(p);
    }
  }

  /// Načte uloženou KV cache; false = nešlo (soubor neplatný/jiný model).
  bool loadState(String path) {
    final p = path.toNativeUtf8();
    try {
      return _loadState(p) == 0;
    } finally {
      malloc.free(p);
    }
  }

  void unload() => _unload();
}
