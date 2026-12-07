const assert = require('assert');
const fs = require('fs');
const path = require('path');
const ts = require('typescript');

const sourcePath = path.join(__dirname, '..', 'downloadMetadata.ts');
const source = fs.readFileSync(sourcePath, 'utf8');
const compiled = ts.transpileModule(source, {
  compilerOptions: {
    module: ts.ModuleKind.CommonJS,
    target: ts.ScriptTarget.ES2020,
  },
  fileName: sourcePath,
}).outputText;
const moduleUnderTest = { exports: {} };

new Function('exports', 'require', 'module', '__filename', '__dirname', compiled)(
  moduleUnderTest.exports,
  require,
  moduleUnderTest,
  sourcePath,
  path.dirname(sourcePath)
);

const { canStartDownload, pickArtworkUrl } = moduleUnderTest.exports;
assert.strictEqual(typeof canStartDownload, 'function', 'canStartDownload não foi implementada');
assert.strictEqual(typeof pickArtworkUrl, 'function', 'pickArtworkUrl não foi implementada');

const parsed = { title: 'Música', artist: 'Artista', albumArtist: 'Artista', fileBase: 'Música - Artista' };
const candidates = [{ artworkUrl: 'https://example.com/primeira.jpg' }];

assert.strictEqual(
  canStartDownload(parsed, 'https://youtube.com/watch?v=1', null, true),
  false,
  'O download não pode iniciar enquanto as capas estão sendo buscadas'
);
assert.strictEqual(
  canStartDownload(parsed, 'https://youtube.com/watch?v=1', null, false),
  true,
  'O download deve ser liberado quando os dados estiverem prontos'
);
assert.strictEqual(
  pickArtworkUrl(null, candidates),
  candidates[0].artworkUrl,
  'A primeira capa exibida deve ser aplicada mesmo sem um segundo toque'
);
assert.strictEqual(
  pickArtworkUrl('https://example.com/escolhida.jpg', candidates),
  'https://example.com/escolhida.jpg',
  'Uma escolha explícita deve prevalecer sobre a primeira capa'
);

console.log('Seleção de capa e bloqueio do download validados.');
