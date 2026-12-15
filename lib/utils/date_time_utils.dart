/// DateTime utility functions
///
/// Provides reusable time formatting utilities. All functions accept current
/// time as parameter to enable testing without relying on DateTime.now().
///
/// Number formatting lives in `DisplayUtils.formatCount`.
class DateTimeUtils {
  // Private constructor to prevent instantiation
  DateTimeUtils._();

  /// Elapsed time rounded down from [currentTime] (defaults to now).
  /// Future dates and ages under five seconds read as "now". Months use
  /// 30-day intervals capped at 11 until the first 365-day year is complete.
  static String formatTimeAgo(DateTime dateTime, {DateTime? currentTime}) {
    final elapsed = (currentTime ?? DateTime.now()).difference(dateTime);
    if (elapsed.inSeconds < 5) {
      return 'now';
    }
    if (elapsed.inSeconds < 60) {
      return '${elapsed.inSeconds}s';
    }
    if (elapsed.inMinutes < 60) {
      return '${elapsed.inMinutes}m';
    }
    if (elapsed.inHours < 24) {
      return '${elapsed.inHours}h';
    }
    if (elapsed.inDays < 30) {
      return '${elapsed.inDays}d';
    }
    if (elapsed.inDays < 365) {
      return '${(elapsed.inDays ~/ 30).clamp(1, 11)}mo';
    }
    return '${elapsed.inDays ~/ 365}y';
  }

  /// Format datetime as full date/time string like Bluesky
  ///
  /// Example: "12:01PM · Dec 26, 2025"
  ///
  /// [dateTime] is the time to format. The output is in the device's local
  /// time, whether [dateTime] is UTC or local.
  static String formatFullDateTime(DateTime dateTime) {
    final localDateTime = dateTime.toLocal();
    final hour = localDateTime.hour;
    final minute = localDateTime.minute.toString().padLeft(2, '0');
    final period = hour >= 12 ? 'PM' : 'AM';
    final hour12 = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour);

    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    assert(
      localDateTime.month >= 1 && localDateTime.month <= 12,
      'Invalid month',
    );
    final month = months[localDateTime.month - 1];
    final day = localDateTime.day;
    final year = localDateTime.year;

    return '$hour12:$minute$period · $month $day, $year';
  }

  /// Format datetime as "Joined Month Year" string
  ///
  /// Example: "Joined January 2025"
  ///
  /// [dateTime] is the account creation date. The month and year are in the
  /// device's local time, whether [dateTime] is UTC or local.
  static String formatJoinedDate(DateTime dateTime) {
    final localDateTime = dateTime.toLocal();
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    assert(
      localDateTime.month >= 1 && localDateTime.month <= 12,
      'Invalid month',
    );
    final month = months[localDateTime.month - 1];
    return 'Joined $month ${localDateTime.year}';
  }
}
