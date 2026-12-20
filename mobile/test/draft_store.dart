import 'dart:async';

import 'package:ai_assistant/personal_storage.dart';

class DraftState {
  String? value;
  bool fail = false;
  Completer<void>? wait;
  int attempts = 0;
}

class TestDraft extends PersonalStorage {
  TestDraft(this.state);
  final DraftState state;

  @override
  Future<String?> getString(String key) async => state.value;
  @override
  Future<void> setString(String key, String next) async {
    state.attempts++;
    await state.wait?.future;
    if (state.fail) throw StateError('locked');
    state.value = next;
  }

  @override
  Future<void> remove(String key) async => state.value = null;
}
