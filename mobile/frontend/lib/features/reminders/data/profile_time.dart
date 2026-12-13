import 'package:timezone/data/latest.dart' as timezone_data;
import 'package:timezone/timezone.dart' as timezone;

bool _timezoneDataInitialized = false;

DateTime currentDateInTimezone(String timezoneName, {DateTime? now}) {
  if (!_timezoneDataInitialized) {
    timezone_data.initializeTimeZones();
    _timezoneDataInitialized = true;
  }
  final location = timezoneLocation(timezoneName);
  final localNow = timezone.TZDateTime.from(now ?? DateTime.now(), location);
  return DateTime(localNow.year, localNow.month, localNow.day);
}

DateTime dateTimeInTimezone(DateTime instant, String timezoneName) {
  if (!_timezoneDataInitialized) {
    timezone_data.initializeTimeZones();
    _timezoneDataInitialized = true;
  }
  return timezone.TZDateTime.from(
    instant.toUtc(),
    timezoneLocation(timezoneName),
  );
}

timezone.Location timezoneLocation(String timezoneName) {
  if (!_timezoneDataInitialized) {
    timezone_data.initializeTimeZones();
    _timezoneDataInitialized = true;
  }
  return timezone.getLocation(timezoneName == 'UTC' ? 'Etc/UTC' : timezoneName);
}
