import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../state/latest_save.dart';
import '../domain/app_preferences_repository.dart';
import 'app_preferences_provider.dart';

part 'app_hour_format.g.dart';

@Riverpod(keepAlive: true)
class AppHourFormat extends _$AppHourFormat {
  final _save = LatestSave();

  @override
  Future<PreferredHours> build() {
    _save.start(ref);
    return ref.watch(appPreferencesRepositoryProvider).loadHourFormat();
  }

  Future<bool> select(PreferredHours format) async {
    if (state.isLoading || state.valueOrNull == format) return true;
    final repository = ref.read(appPreferencesRepositoryProvider);
    final result = await _save.run(
      shown: AsyncData(state.valueOrNull ?? PreferredHours.h24),
      emit: (value) => state = value,
      action: () async {
        await repository.saveHourFormat(format);
        return format;
      },
    );
    return !result.hasError;
  }
}
