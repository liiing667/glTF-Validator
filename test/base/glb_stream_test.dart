import 'dart:async';
import 'dart:typed_data';

import 'package:gltf/gltf.dart';
import 'package:test/test.dart';

Uint8List _buildGlbBytes(List<int> jsonBytes, List<int> binBytes) {
  final jsonLen = jsonBytes.length;
  final binLen = binBytes.length;
  final totalLen = 12 + 8 + jsonLen + 8 + binLen;
  final buf = ByteData(totalLen);

  var off = 0;
  buf.setUint32(off, 0x46546C67, Endian.little);
  off += 4;
  buf.setUint32(off, 2, Endian.little);
  off += 4;
  buf.setUint32(off, totalLen, Endian.little);
  off += 4;

  buf.setUint32(off, jsonLen, Endian.little);
  off += 4;
  buf.setUint32(off, 0x4E4F534A, Endian.little);
  off += 4;
  for (var i = 0; i < jsonLen; i++) {
    buf.setUint8(off++, jsonBytes[i]);
  }

  buf.setUint32(off, binLen, Endian.little);
  off += 4;
  buf.setUint32(off, 0x004E4942, Endian.little);
  off += 4;
  for (var i = 0; i < binLen; i++) {
    buf.setUint8(off++, binBytes[i]);
  }

  return buf.buffer.asUint8List();
}

void main() {
  group('GLB streaming', () {
    final jsonBytes =
        '{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],'
        '"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{}}]}]}'
            .codeUnits;
    final binBytes =
        Uint8List.fromList(List<int>.generate(100, (i) => i & 0xFF));
    final fullGlb = _buildGlbBytes(jsonBytes, binBytes);

    test('glb-flow=header-ok;json-half;wait — pause checkpoint', () async {
      final ctrl = StreamController<List<int>>();
      final reader = GlbReader(ctrl.stream);
      final future = reader.read();

      final headerLen = 12;
      final chunkHeaderLen = 8;
      final jsonDataStart = headerLen + chunkHeaderLen;
      final halfJsonOffset = jsonDataStart + jsonBytes.length ~/ 2;

      // header-ok
      ctrl.add(fullGlb.sublist(0, headerLen));
      await Future.delayed(Duration.zero);
      // json-half
      ctrl.add(fullGlb.sublist(headerLen, halfJsonOffset));
      await Future.delayed(Duration.zero);

      // Network interruption: close stream mid-JSON
      ctrl.close();

      final result = await future;

      print('');
      print('=== Pause checkpoint (json-half, stream closed) ===');
      print('| result exists | JSON present | buffer length |');
      print('|---------------|--------------|---------------|');
      print('| ${result != null ? 'true          ' : 'false         '}'
          '| ${result?.gltf != null ? 'true         ' : 'false        '}'
          '| ${result?.buffer?.length ?? 0}             |');

      expect(result, isNotNull, reason: 'Result must exist after abort');
      expect(result.gltf, isNull, reason: 'JSON must not be present');
      expect(result.buffer, isNull,
          reason: 'Binary buffer must not be exposed when JSON incomplete');
    });

    test('glb-flow=…json-complete;read-buffer — completion checkpoint',
        () async {
      final ctrl = StreamController<List<int>>();
      final reader = GlbReader(ctrl.stream);
      final future = reader.read();

      final headerLen = 12;
      final chunkHeaderLen = 8;
      final jsonDataStart = headerLen + chunkHeaderLen;
      final jsonDataEnd = jsonDataStart + jsonBytes.length;
      final binChunkHeaderStart = jsonDataEnd;
      final binDataStart = binChunkHeaderStart + chunkHeaderLen;

      // Feed full GLB in chunks simulating streaming
      ctrl.add(fullGlb.sublist(0, headerLen));
      await Future.delayed(Duration.zero);
      ctrl.add(
          fullGlb.sublist(headerLen, jsonDataStart));
      await Future.delayed(Duration.zero);
      ctrl.add(fullGlb.sublist(jsonDataStart, jsonDataEnd));
      await Future.delayed(Duration.zero);
      ctrl.add(
          fullGlb.sublist(binChunkHeaderStart, binDataStart));
      await Future.delayed(Duration.zero);
      ctrl.add(fullGlb.sublist(binDataStart));
      await Future.delayed(Duration.zero);
      ctrl.close();

      final result = await future;

      print('');
      print('=== Completion checkpoint (json-complete, read-buffer) ===');
      print('| result exists | JSON present | buffer length |');
      print('|---------------|--------------|---------------|');
      print('| ${result != null ? 'true          ' : 'false         '}'
          '| ${result?.gltf != null ? 'true         ' : 'false        '}'
          '| ${result?.buffer?.length ?? 0}             |');

      expect(result, isNotNull, reason: 'Result must exist');
      expect(result.gltf, isNotNull, reason: 'JSON must be present');
      expect(result.buffer, isNotNull, reason: 'Buffer must be present');
      expect(result.buffer.length, equals(binBytes.length),
          reason: 'Buffer length must match BIN chunk');
    });
  });
}
