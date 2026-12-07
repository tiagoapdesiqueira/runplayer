const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const pluginPath = path.join(__dirname, '..', 'plugins', 'withRunplayerDownloader.js');
const source = fs.readFileSync(pluginPath, 'utf8');
let shellScript = '';

const project = {
  getFirstTarget: () => ({ uuid: 'RUNPLAYER_TARGET' }),
  hash: { project: { objects: { PBXShellScriptBuildPhase: {} } } },
  addBuildPhase: (_files, _type, _name, _target, options) => {
    shellScript = options.shellScript;
  },
};

const sandbox = {
  module: { exports: {} },
  exports: {},
  require: (name) => {
    assert.strictEqual(name, '@expo/config-plugins');
    return {
      withXcodeProject: (_config, action) => action({ modResults: project }),
    };
  },
};

vm.runInNewContext(source, sandbox, { filename: pluginPath });
sandbox.module.exports({});

assert(shellScript, 'O plugin não adicionou a fase de build do Python');
const lines = shellScript.split('\n');
const frameworkAssignment = lines.find((line) => line.startsWith('PY_XCFRAMEWORK='));
assert(frameworkAssignment, 'PY_XCFRAMEWORK não foi definido');

const frameworkPath = frameworkAssignment.slice('PY_XCFRAMEWORK='.length).replace(/^"|"$/g, '');
assert(!frameworkPath.startsWith('/'), 'PY_XCFRAMEWORK deve ser relativo ao PROJECT_DIR');
assert(!frameworkPath.includes('$SRCROOT'), 'PY_XCFRAMEWORK não pode conter um caminho absoluto');
assert(
  lines.includes('source "$PROJECT_DIR/$PY_XCFRAMEWORK/build/utils.sh"'),
  'utils.sh deve ser carregado pelo mesmo caminho relativo usado por install_python'
);

const copyApp = lines.indexOf('ditto "$PY_ROOT/Resources/app" "$CODESIGNING_FOLDER_PATH/app"');
const copyPackages = lines.indexOf(
  'ditto "$PY_ROOT/Resources/app_packages" "$CODESIGNING_FOLDER_PATH/app_packages"'
);
const install = lines.indexOf('install_python "$PY_XCFRAMEWORK" app app_packages');
const adHocIdentity = lines.indexOf(
  'if [ -z "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then EXPANDED_CODE_SIGN_IDENTITY="-"; fi'
);

assert(copyApp >= 0, 'Os módulos próprios do app não são copiados');
assert(copyPackages >= 0, 'Os pacotes do yt-dlp não são copiados');
assert(adHocIdentity >= 0, 'Builds sem certificado precisam assinar frameworks internos de forma ad-hoc');
assert(install > copyApp && install > copyPackages, 'install_python deve rodar após copiar os recursos');
assert(install > adHocIdentity, 'A identidade ad-hoc deve ser definida antes de install_python');

console.log('Build phase do Python validada.');
