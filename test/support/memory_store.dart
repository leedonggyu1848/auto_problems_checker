import 'package:wordmark/data/local_store.dart';

class MemoryStore extends LocalStore {
  MemoryStore(super.root);
  @override
  Future<void> save(Map<String, dynamic> state) async {}
}
