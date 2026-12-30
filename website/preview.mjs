// Portable offline preview. Embed every language and all devices.
import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
const directory = new URL('./lvly/', import.meta.url);
const read = path => readFileSync(new URL(path, directory));
const destination = process.argv[2];
if (!destination?.endsWith('.html')) throw Error('Specify an HTML output path.');
const images = {};
for (const name of readdirSync(new URL('images/', directory))) {
  if (!/\.(webp|jpg|png|svg)$/.test(name)) continue;
  const path = 'images/' + name;
  const type = name.split('.').pop().replace('jpg', 'jpeg').replace('svg', 'svg+xml');
  images[path] = 'data:image/' + type + ';base64,' + read(path).toString('base64');
}
const html = read('index.html').toString()
  .replace('<link rel="stylesheet" href="style.css">', () => '<style>' + read('style.css') + '</style>')
  .replace('<script defer src="app.js"></script>', '')
  .replace(/images\/[a-z-]+\.(jpg|png|webp|svg)/g, path => images[path])
  .replace('</body>', () => '<script>window.lvlyImages=' + JSON.stringify(images) + ';\n' + read('app.js') + '</script></body>');
writeFileSync(destination, html, { flag: 'wx' });
