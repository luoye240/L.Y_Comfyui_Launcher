import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:onnxruntime/onnxruntime.dart';
import 'package:onnxruntime/src/bindings/onnxruntime_bindings_generated.dart'
    as bg;

import '../../l10n/l10n.dart';

class OnnxException implements Exception {
  const OnnxException(this.message);

  final String message;

  @override
  String toString() => message;
}

const _outputNames = [
  'probabilities',
  'output',
  'predictions',
  'prediction',
  'probs',
  'logits',
];

void ensureOrtEnv() {
  try {
    OrtEnv.instance.ptr;
  } on Object {
    OrtEnv.instance.init();
  }
}

OrtSession openOrtSession(String modelPath) {
  ensureOrtEnv();
  if (!Platform.isWindows) {
    final opts = OrtSessionOptions()
      ..setInterOpNumThreads(1)
      ..setIntraOpNumThreads(2)
      ..setSessionGraphOptimizationLevel(GraphOptimizationLevel.ortEnableAll);
    try {
      return OrtSession.fromFile(File(modelPath), opts);
    } finally {
      opts.release();
    }
  }

  final api = OrtEnv.instance.ortApiPtr.ref;
  final optionsPtrPtr = calloc<ffi.Pointer<bg.OrtSessionOptions>>();
  final sessionPtrPtr = calloc<ffi.Pointer<bg.OrtSession>>();
  final pathPtr = File(modelPath).absolute.path.toNativeUtf16();
  ffi.Pointer<bg.OrtSessionOptions>? options;
  try {
    OrtStatus.checkOrtStatus(
      api.CreateSessionOptions.asFunction<
        bg.OrtStatusPtr Function(ffi.Pointer<ffi.Pointer<bg.OrtSessionOptions>>)
      >()(optionsPtrPtr),
    );
    options = optionsPtrPtr.value;
    OrtStatus.checkOrtStatus(
      api.SetInterOpNumThreads.asFunction<
        bg.OrtStatusPtr Function(ffi.Pointer<bg.OrtSessionOptions>, int)
      >()(options, 1),
    );
    OrtStatus.checkOrtStatus(
      api.SetIntraOpNumThreads.asFunction<
        bg.OrtStatusPtr Function(ffi.Pointer<bg.OrtSessionOptions>, int)
      >()(options, 2),
    );
    OrtStatus.checkOrtStatus(
      api.SetSessionGraphOptimizationLevel.asFunction<
        bg.OrtStatusPtr Function(ffi.Pointer<bg.OrtSessionOptions>, int)
      >()(options, GraphOptimizationLevel.ortEnableAll.value),
    );
    OrtStatus.checkOrtStatus(
      api.CreateSession.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtEnv>,
          ffi.Pointer<ffi.Char>,
          ffi.Pointer<bg.OrtSessionOptions>,
          ffi.Pointer<ffi.Pointer<bg.OrtSession>>,
        )
      >()(OrtEnv.instance.ptr, pathPtr.cast<ffi.Char>(), options, sessionPtrPtr),
    );
    return OrtSession.fromAddress(sessionPtrPtr.value.address);
  } finally {
    if (options != null) {
      api.ReleaseSessionOptions.asFunction<
        void Function(ffi.Pointer<bg.OrtSessionOptions>)
      >()(options);
    }
    calloc.free(pathPtr);
    calloc.free(optionsPtrPtr);
    calloc.free(sessionPtrPtr);
  }
}

List<int> ortSessionInputShape(OrtSession session, int index) {
  final api = OrtEnv.instance.ortApiPtr.ref;
  final typeInfoPtrPtr = calloc<ffi.Pointer<bg.OrtTypeInfo>>();
  final tensorInfoPtrPtr =
      calloc<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>();
  final dimCountPtr = calloc<ffi.Size>();
  ffi.Pointer<bg.OrtTypeInfo>? typeInfo;
  try {
    final sessionPtr = ffi.Pointer<bg.OrtSession>.fromAddress(session.address);
    OrtStatus.checkOrtStatus(
      api.SessionGetInputTypeInfo.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtSession>,
          int,
          ffi.Pointer<ffi.Pointer<bg.OrtTypeInfo>>,
        )
      >()(sessionPtr, index, typeInfoPtrPtr),
    );
    typeInfo = typeInfoPtrPtr.value;
    OrtStatus.checkOrtStatus(
      api.CastTypeInfoToTensorInfo.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtTypeInfo>,
          ffi.Pointer<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>,
        )
      >()(typeInfo, tensorInfoPtrPtr),
    );
    final tensorInfo = tensorInfoPtrPtr.value;
    if (tensorInfo == ffi.nullptr) return const [];
    OrtStatus.checkOrtStatus(
      api.GetDimensionsCount.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
          ffi.Pointer<ffi.Size>,
        )
      >()(tensorInfo, dimCountPtr),
    );
    final count = dimCountPtr.value;
    if (count == 0) return const [];
    final dimsPtr = calloc<ffi.Int64>(count);
    try {
      OrtStatus.checkOrtStatus(
        api.GetDimensions.asFunction<
          bg.OrtStatusPtr Function(
            ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
            ffi.Pointer<ffi.Int64>,
            int,
          )
        >()(tensorInfo, dimsPtr, count),
      );
      return [for (var i = 0; i < count; i++) dimsPtr[i]];
    } finally {
      calloc.free(dimsPtr);
    }
  } finally {
    if (typeInfo != null) {
      api.ReleaseTypeInfo.asFunction<void Function(ffi.Pointer<bg.OrtTypeInfo>)>()(
        typeInfo,
      );
    }
    calloc.free(typeInfoPtrPtr);
    calloc.free(tensorInfoPtrPtr);
    calloc.free(dimCountPtr);
  }
}

List<int> ortTensorShape(OrtValue value) {
  final api = OrtEnv.instance.ortApiPtr.ref;
  final infoPtrPtr = calloc<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>();
  final dimCountPtr = calloc<ffi.Size>();
  ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>? info;
  try {
    OrtStatus.checkOrtStatus(
      api.GetTensorTypeAndShape.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtValue>,
          ffi.Pointer<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>,
        )
      >()(value.ptr, infoPtrPtr),
    );
    info = infoPtrPtr.value;
    OrtStatus.checkOrtStatus(
      api.GetDimensionsCount.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
          ffi.Pointer<ffi.Size>,
        )
      >()(info, dimCountPtr),
    );
    final count = dimCountPtr.value;
    if (count == 0) return const [];
    final dimsPtr = calloc<ffi.Int64>(count);
    try {
      OrtStatus.checkOrtStatus(
        api.GetDimensions.asFunction<
          bg.OrtStatusPtr Function(
            ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
            ffi.Pointer<ffi.Int64>,
            int,
          )
        >()(info, dimsPtr, count),
      );
      return [for (var i = 0; i < count; i++) dimsPtr[i]];
    } finally {
      calloc.free(dimsPtr);
    }
  } finally {
    if (info != null) {
      api.ReleaseTensorTypeAndShapeInfo.asFunction<
        void Function(ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>)
      >()(info);
    }
    calloc.free(infoPtrPtr);
    calloc.free(dimCountPtr);
  }
}

List<double> ortTensorFloats(OrtValue value) {
  final api = OrtEnv.instance.ortApiPtr.ref;
  final infoPtrPtr = calloc<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>();
  final typePtr = calloc<ffi.Int32>();
  final elemCountPtr = calloc<ffi.Size>();
  final dataPtrPtr = calloc<ffi.Pointer<ffi.Void>>();
  ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>? info;
  try {
    OrtStatus.checkOrtStatus(
      api.GetTensorTypeAndShape.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtValue>,
          ffi.Pointer<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>,
        )
      >()(value.ptr, infoPtrPtr),
    );
    info = infoPtrPtr.value;
    OrtStatus.checkOrtStatus(
      api.GetTensorElementType.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
          ffi.Pointer<ffi.Int32>,
        )
      >()(info, typePtr),
    );
    OrtStatus.checkOrtStatus(
      api.GetTensorShapeElementCount.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
          ffi.Pointer<ffi.Size>,
        )
      >()(info, elemCountPtr),
    );
    final count = elemCountPtr.value;
    if (count == 0) return const [];
    OrtStatus.checkOrtStatus(
      api.GetTensorMutableData.asFunction<
        bg.OrtStatusPtr Function(
          ffi.Pointer<bg.OrtValue>,
          ffi.Pointer<ffi.Pointer<ffi.Void>>,
        )
      >()(value.ptr, dataPtrPtr),
    );
    final raw = dataPtrPtr.value;
    final dtype = ONNXTensorElementDataType.valueOf(typePtr.value);
    return switch (dtype) {
      ONNXTensorElementDataType.float => List<double>.from(
        raw.cast<ffi.Float>().asTypedList(count),
      ),
      ONNXTensorElementDataType.double => List<double>.from(
        raw.cast<ffi.Double>().asTypedList(count),
      ),
      ONNXTensorElementDataType.float16 => [
        for (final h in raw.cast<ffi.Uint16>().asTypedList(count)) _f16ToF32(h),
      ],
      ONNXTensorElementDataType.int64 => [
        for (final v in raw.cast<ffi.Int64>().asTypedList(count)) v.toDouble(),
      ],
      ONNXTensorElementDataType.int32 => [
        for (final v in raw.cast<ffi.Int32>().asTypedList(count)) v.toDouble(),
      ],
      _ => _flattenFallback(value.value),
    };
  } finally {
    if (info != null) {
      api.ReleaseTensorTypeAndShapeInfo.asFunction<
        void Function(ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>)
      >()(info);
    }
    calloc.free(infoPtrPtr);
    calloc.free(typePtr);
    calloc.free(elemCountPtr);
    calloc.free(dataPtrPtr);
  }
}

List<double> _flattenFallback(Object? raw) {
  final out = <double>[];
  void walk(Object? v) {
    if (v is num) {
      out.add(v.toDouble());
    } else if (v is List) {
      for (final e in v) {
        walk(e);
      }
    }
  }

  walk(raw);
  return out;
}

double _f16ToF32(int h) {
  final sign = (h & 0x8000) << 16;
  final exp = (h >> 10) & 0x1F;
  final mant = h & 0x03FF;
  int bits;
  if (exp == 0) {
    if (mant == 0) {
      bits = sign;
    } else {
      var m = mant;
      var e = -1;
      do {
        e++;
        m <<= 1;
      } while ((m & 0x0400) == 0);
      bits = sign | ((127 - 15 - e) << 23) | ((m & 0x03FF) << 13);
    }
  } else if (exp == 0x1F) {
    bits = sign | 0x7F800000 | (mant << 13);
  } else {
    bits = sign | ((exp + 112) << 23) | (mant << 13);
  }
  final bd = ByteData(4)..setUint32(0, bits, Endian.little);
  return bd.getFloat32(0, Endian.little);
}

class OnnxModel {
  OnnxModel._(this._session, this.inputs, this._output);

  final OrtSession _session;
  final List<({String name, List<int> shape})> inputs;
  final String _output;

  static Future<OnnxModel> load(String path) async {
    OrtSession? created;
    try {
      final session = openOrtSession(path);
      created = session;
      final inputList = <({String name, List<int> shape})>[
        for (var i = 0; i < session.inputCount; i++)
          (
            name: session.inputNames[i],
            shape: ortSessionInputShape(session, i),
          ),
      ];
      final outputs = session.outputNames;
      final pickedOutput =
          _outputNames
              .map(
                (want) =>
                    outputs.where((o) => o.toLowerCase() == want).firstOrNull,
              )
              .nonNulls
              .firstOrNull ??
          outputs.first;
      final model = OnnxModel._(session, inputList, pickedOutput);
      created = null;
      return model;
    } on OnnxException {
      rethrow;
    } on Object catch (e) {
      throw OnnxException(tr('模型加载失败:{0}', [_brief(e)]));
    } finally {
      created?.release();
    }
  }

  Future<List<double>> run(
    Map<String, ({Object data, List<int> shape})> feeds,
  ) async {
    final made = <OrtValue>[];
    final runOptions = OrtRunOptions();
    try {
      final inputs = <String, OrtValue>{};
      for (final e in feeds.entries) {
        final rawData = e.value.data;
        final listData = rawData is List ? rawData : <Object>[rawData];
        final v = OrtValueTensor.createTensorWithDataList(
          listData,
          e.value.shape,
        );
        made.add(v);
        inputs[e.key] = v;
      }
      final outputs = _session.run(runOptions, inputs, [_output]);
      for (final o in outputs) {
        if (o != null) made.add(o);
      }
      final first = outputs.firstWhere((o) => o != null, orElse: () => null);
      if (first == null) return const [];
      return ortTensorFloats(first);
    } on OnnxException {
      rethrow;
    } on Object catch (e) {
      throw OnnxException(tr('推理失败:{0}', [_brief(e)]));
    } finally {
      runOptions.release();
      for (final v in made) {
        v.release();
      }
    }
  }

  Future<void> close() async {
    _session.release();
  }
}

String _brief(Object error) {
  final text = error.toString().trim();
  return text.length > 200 ? '${text.substring(0, 200)}…' : text;
}
