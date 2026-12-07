const assert = require('assert');
const fs = require('fs');
const path = require('path');
const ts = require('typescript');

const sourcePath = path.join(__dirname, '..', 'downloadMetadata.ts');
const appSource = fs.readFileSync(path.join(__dirname, '..', 'App.tsx'), 'utf8');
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
  canStartDownload(parsed, 'https://youtube.com/watch?v=1', null, false, null),
  false,
  'O download deve aguardar uma escolha explícita de capa'
);
assert.strictEqual(
  pickArtworkUrl(null, candidates),
  undefined,
  'Nenhuma capa deve ser aplicada silenciosamente'
);
assert.strictEqual(
  pickArtworkUrl('https://example.com/escolhida.jpg', candidates),
  'https://example.com/escolhida.jpg',
  'Uma escolha explícita deve prevalecer sobre a primeira capa'
);
assert.strictEqual(
  canStartDownload(
    parsed,
    'https://youtube.com/watch?v=1',
    null,
    false,
    'https://example.com/escolhida.jpg'
  ),
  true,
  'O download deve ser liberado depois que a capa for escolhida'
);

assert(
  appSource.includes('visible={nameEditorOpen}') && appSource.includes('Editar título e artista'),
  'A edição de Título - Artista deve acontecer em um modal separado'
);
assert(
  appSource.includes('Toque em uma capa para liberar o download.'),
  'A tela deve explicar que a escolha explícita da capa é obrigatória'
);

console.log('Seleção de capa e bloqueio do download validados.');
