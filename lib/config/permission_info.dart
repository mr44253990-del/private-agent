/// Shared permission explanations, used by both the onboarding permission
/// page and the Settings permission cards so the two can never drift apart.
/// (Phase 1 item (c).)
class PermissionInfo {
  final String title;
  final String why;
  final String id;
  const PermissionInfo({
    required this.id,
    required this.title,
    required this.why,
  });

  static const accessibility = PermissionInfo(
    id: 'accessibility',
    title: 'Accessibility (Screen Control)',
    why:
        'Lets Rakib Assistant read what is on screen and tap, type and scroll '
        'for you. Without it, it cannot do tasks in other apps. This is the '
        'only required permission.',
  );
  static const microphone = PermissionInfo(
    id: 'microphone',
    title: 'Microphone',
    why:
        'Lets you talk to Rakib Assistant hands-free. Voice is recognised on '
        'your device when an offline model is downloaded, otherwise by the '
        'speech engine you choose in Settings > Voice.',
  );
  static const overlay = PermissionInfo(
    id: 'overlay',
    title: 'Display over other apps',
    why:
        'Lets Rakib Assistant float as a small bubble over other apps so you '
        'can talk to it and watch tasks without leaving what you are doing. '
        'You can turn it off anytime in Settings.',
  );
  static const notifications = PermissionInfo(
    id: 'notifications',
    title: 'Notifications',
    why:
        'Lets Rakib Assistant tell you when a task finishes and keep the '
        'Telegram listener alive in the background.',
  );
  static const contacts = PermissionInfo(
    id: 'contacts',
    title: 'Contacts',
    why: 'Lets Rakib Assistant find a phone number when you ask to call or message someone by name.',
  );
  static const phone = PermissionInfo(
    id: 'phone',
    title: 'Phone',
    why: 'Lets Rakib Assistant place calls for you (the dialer still opens so you can see the number first).',
  );
  static const sms = PermissionInfo(
    id: 'sms',
    title: 'SMS',
    why: 'Lets Rakib Assistant open your Messages app with a number and text prefilled — you always press Send yourself.',
  );
  // Phase 5 item 9: the agent needs files + photos/media to act on
  // them (read a file, save a download, use a photo) — always Agent mode.
  static const files = PermissionInfo(
    id: 'files',
    title: 'File Manager',
    why: 'Lets Rakib Assistant read and write files on your phone so it can open, save and attach files for your tasks. Granted in system Settings (All files access).',
  );
  static const photos = PermissionInfo(
    id: 'photos',
    title: 'Photos',
    why: 'Lets Rakib Assistant see and use your photos when you ask it to share, describe or attach one.',
  );
  static const mediaVideos = PermissionInfo(
    id: 'media_videos',
    title: 'Media videos',
    why: 'Lets Rakib Assistant see and use your videos when you ask it to share or play one.',
  );

  static const List<PermissionInfo> all = [
    accessibility,
    microphone,
    overlay,
    notifications,
    contacts,
    phone,
    sms,
    files,
    photos,
    mediaVideos,
  ];

  /// Privacy disclosure shown in onboarding and Settings (audit §7 item 9).
  static const String privacyDisclosure =
      'Screen text visible during a task is sent to the AI provider you '
      'choose (DeepSeek, NVIDIA, Groq or your own server) so it can decide '
      'the next tap. Password, PIN and OTP fields are never included. Voice '
      'with the System recogniser may go to Google; offline voice stays on '
      'your device. Nothing else leaves the device.';
}
