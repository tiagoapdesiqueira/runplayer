const assert = require('assert');
const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..');
const app = fs.readFileSync(path.join(root, 'App.tsx'), 'utf8');
const config = fs.readFileSync(path.join(root, 'app.json'), 'utf8');
const pkg = fs.readFileSync(path.join(root, 'package.json'), 'utf8');
const preview = fs.readFileSync(path.join(root, 'preview', 'index.html'), 'utf8');
const readme = fs.readFileSync(path.join(root, 'README.md'), 'utf8');
const forbiddenFiles = ['autoPause.ts', 'healthkit.ts', 'workout.ts', 'workoutHistory.ts'];

for (const text of ['Iniciar treino', 'Histórico de treinos', 'WorkoutStats', 'workoutHistory']) {
  assert(!app.includes(text), `App.tsx ainda contém funcionalidade de corrida: ${text}`);
  assert(!preview.includes(text), `A prévia ainda contém funcionalidade de corrida: ${text}`);
}
assert(!readme.includes('pensado para corrida'), 'O README ainda descreve o app como aplicativo de corrida');
for (const text of ['expo-location', 'expo-sensors', 'react-native-healthkit', 'NSLocation', 'NSMotion', 'NSHealth']) {
  assert(!config.includes(text), `app.json ainda solicita recurso de corrida: ${text}`);
  assert(!pkg.includes(text), `package.json ainda depende de recurso de corrida: ${text}`);
}
for (const file of forbiddenFiles) {
  assert(!fs.existsSync(path.join(root, file)), `Arquivo exclusivo de corrida ainda existe: ${file}`);
}

console.log('O aplicativo contém somente funcionalidades de música.');
