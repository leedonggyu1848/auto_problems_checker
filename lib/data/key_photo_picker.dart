import '../domain/limits.dart';

import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

import 'local_store.dart';
import 'vlm_provider.dart';

class KeyPhotoPicker {
  final bool prepare;
  KeyPhotoPicker({this.prepare = true});

  Future<Uint8List> read(Uint8List bytes) async =>
      prepare ? prepareImage(bytes) : bytes;
  Future<List<Uint8List>> pick({bool camera = false}) async {
    if (camera) {
      final photo = await ImagePicker().pickImage(source: ImageSource.camera);
      return photo == null ? [] : [await read(await photo.readAsBytes())];
    }
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png'],
    );
    if (prepare && files.length > maxKeyPhotos) {
      throw const ApiFailure('정답지 사진은 최대 $maxKeyPhotos장 선택하세요.');
    }
    final photos = <Uint8List>[];
    for (final file in files) {
      photos.add(await read(await file.readAsBytes()));
      if (prepare) validateKeyPhotos(photos);
    }
    return photos;
  }
}

void validateKeyPhotos(List<Uint8List> photos) {
  if (photos.length > maxKeyPhotos) {
    throw const ApiFailure('정답지 사진은 최대 $maxKeyPhotos장 선택하세요.');
  }
  if (photos.fold<int>(0, (sum, p) => sum + p.length) > maxKeyPhotoBytes) {
    throw const ApiFailure(
      '전송 사진의 합계가 ${maxKeyPhotoMegabytes}MB를 넘습니다. 사진 수를 줄이세요.',
    );
  }
}
