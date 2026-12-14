/// Public GitHub repository used by the Android in-app update checker.
///
/// Keep this separate from ExtraSourcesService: remote media sources can use a
/// different repository, while update manifests belong to PureVideoPC.
class AppUpdateConfig {
  static const String repositoryOwner = 'dovahkiinv';
  static const String repositoryName = 'PureVideoPC';
  static const String manifestBranch = 'main';
  static const String manifestPath = 'app_updates.json';

  static const String manifestUrl =
      'https://raw.githubusercontent.com/$repositoryOwner/$repositoryName/$manifestBranch/$manifestPath';
}
