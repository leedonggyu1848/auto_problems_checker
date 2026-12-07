const maxPages = 10;
const maxKeyPhotos = 20;
const maxKeyPhotoBytes = 12 * 1024 * 1024;
const maxKeyPhotoMegabytes = maxKeyPhotoBytes ~/ (1024 * 1024);

/// Longest answer-key text sent in one extraction request.
const maxKeyTextChars = 30000;
