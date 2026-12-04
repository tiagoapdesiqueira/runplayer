const { withXcodeProject } = require('@expo/config-plugins');

const PHASE_NAME = 'Install RunPlayer embedded Python';

module.exports = function withRunplayerDownloader(config) {
  return withXcodeProject(config, (mod) => {
    const project = mod.modResults;
    const target = project.getFirstTarget().uuid;
    const phases = project.hash.project.objects.PBXShellScriptBuildPhase || {};
    const alreadyAdded = Object.values(phases).some(
      (phase) =>
        phase &&
        typeof phase === 'object' &&
        String(phase.name || '').replace(/^"|"$/g, '') === PHASE_NAME
    );
    if (alreadyAdded) return mod;

    const script = [
      'set -e',
      'PY_ROOT="$SRCROOT/../modules/runplayer-downloader/ios"',
      'source "$PY_ROOT/vendor/Python.xcframework/build/utils.sh"',
      'install_python "$PY_ROOT/vendor/Python.xcframework" "$PY_ROOT/Resources/app"',
      'mkdir -p "$CODESIGNING_FOLDER_PATH/app_packages"',
      'ditto "$PY_ROOT/Resources/app_packages" "$CODESIGNING_FOLDER_PATH/app_packages"',
    ].join('\n');

    project.addBuildPhase([], 'PBXShellScriptBuildPhase', PHASE_NAME, target, {
      shellPath: '/bin/sh',
      shellScript: script,
    });
    return mod;
  });
};
