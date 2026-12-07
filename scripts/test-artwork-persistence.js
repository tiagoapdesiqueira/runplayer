const assert = require('assert');
const fs = require('fs');
const path = require('path');
const ts = require('typescript');

const root = path.join(__dirname, '..');
const sourcePath = path.join(root, 'artworkStorage.ts');
assert(fs.existsSync(sourcePath), 'artworkStorage.ts ainda não foi criado');
const source = fs.readFileSync(sourcePath, 'utf8');
const compiled = ts.transpileModule(source, {
  compilerOptions: {
    module: ts.ModuleKind.CommonJS,
    target: ts.ScriptTarget.ES2020,
  },
  fileName: sourcePath,
}).outputText;
const moduleUnderTest = { exports: {} };
const currentArtworkUri = 'file:///novo/Documents/.runplayer/artwork/download-123.jpg';
const fakeRequire = (id) => {
  if (id === 'expo-file-system') {
    return {
      documentDirectory: 'file:///novo/Documents/',
      getInfoAsync: async (uri) => ({ exists: uri === currentArtworkUri }),
    };
  }
  return require(id);
};
new Function('exports', 'require', 'module', '__filename', '__dirname', compiled)(
  moduleUnderTest.exports,
  fakeRequire,
  moduleUnderTest,
  sourcePath,
  path.dirname(sourcePath)
);

const {
  artworkFileNameFromUri,
  artworkUriFromFileName,
  repairArtworkReference,
} = moduleUnderTest.exports;
const legacy = 'file:///antigo/Documents/.runplayer/artwork/download-123.jpg';
assert.strictEqual(artworkFileNameFromUri(legacy), 'download-123.jpg');
assert.strictEqual(
  artworkUriFromFileName('download-123.jpg'),
  currentArtworkUri,
  'A capa deve ser reconstruída no contêiner atual do iOS'
);

(async () => {
  const repaired = await repairArtworkReference({
    title: 'Música',
    artworkUri: legacy,
  });
  assert.strictEqual(repaired.metadata.artworkUri, currentArtworkUri);
  assert.strictEqual(repaired.metadata.artworkFileName, 'download-123.jpg');
  assert.strictEqual(repaired.needsEmbeddedRefresh, false);

  const native = fs.readFileSync(
    path.join(root, 'modules', 'runplayer-downloader', 'ios', 'RunplayerDownloaderModule.swift'),
    'utf8'
  );
  assert(/"artworkFileName"/.test(native), 'O downloader precisa retornar um identificador estável da capa');
  assert(/readEmbeddedMetadata/.test(native), 'O app precisa conseguir recuperar tags e capa de arquivos M4A');

  console.log('Persistência relocável e recuperação de capas validadas.');
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
