import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skolni_planovac/llm/model_manager.dart';

void main() {
  test('složku modelů najdou stejnou i dotazy ve stejnou chvíli', () async {
    final dir = await Directory.systemTemp.createTemp('planovac_modely');
    addTearDown(() => dir.delete(recursive: true));
    for (var i = 0; i < 30; i++) {
      final m = ModelManager(programDir: dir);
      final files = await Future.wait([
        for (var k = 0; k < 4; k++) m.fileFor(availableModels.first),
      ]);
      expect(files.map((f) => f.path).toSet(), hasLength(1));
      expect(files.first.path, startsWith(dir.path));
    }
  }, skip: Platform.isWindows ? false : 'přenosná složka je jen na Windows');
}
