/// Public Firebase client configuration for PureVideo list sync.
/// Access control is enforced by Authentication and Firestore security rules,
/// not by hiding this API key.
class FirebaseSyncConfig {
  static const String projectId = 'purevideo-sync';
  static const String apiKey = 'AIzaSyCqlezx_NNWwdQWINHdSL6JnNfOS6kjwKw';
  static const String functionsBaseUrl =
      'https://us-central1-purevideo-sync.cloudfunctions.net';

  const FirebaseSyncConfig._();
}
