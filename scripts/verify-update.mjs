// Verify the exact bytes that clients receive using only the app's public key.
import { createPublicKey, verify } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { basename, join } from 'node:path';
import assert from 'node:assert/strict';

const [app, directory] = process.argv.slice(2);
if (!directory) throw Error('Usage: node scripts/verify-update.mjs /path/LVLY.app /path/updates');
const property = key => execFileSync('plutil',
  ['-extract', key, 'raw', '-o', '-', join(app, 'Contents/Info.plist')], {encoding: 'utf8'}).trim();
const key = createPublicKey({
  key: Buffer.concat([Buffer.from('302a300506032b6570032100', 'hex'), Buffer.from(property('SUPublicEDKey'), 'base64')]),
  format: 'der', type: 'spki'
});
const feed = readFileSync(join(directory, 'appcast.xml'));
const xml = feed.toString('utf8');
const [, signature, length] = xml.match(/<!-- sparkle-signatures:\nedSignature: (\S+)\nlength: (\d+)\n-->\s*$/) || [];
assert(signature && feed.subarray(+length).toString().startsWith('<!-- sparkle-signatures:'));
assert(verify(null, feed.subarray(0, +length), key, Buffer.from(signature, 'base64')), 'Invalid feed signature');
const tag = name => xml.match(new RegExp('<sparkle:' + name + '>([^<]+)</sparkle:' + name + '>'))?.[1];
assert.equal(tag('bundleIdentifier'), property('CFBundleIdentifier'));
assert.equal(tag('version'), property('CFBundleVersion'));
const enclosure = xml.match(/<enclosure [^>]+>/)[0];
const attribute = name => enclosure.match(new RegExp(' ' + name + '="([^"]+)"'))[1];
const file = basename(attribute('url'));
assert.equal(attribute('url'), new URL(file, property('SUFeedURL')).href);
const archive = readFileSync(join(directory, file));
assert.equal(archive.length, +attribute('length'));
assert(verify(null, archive, key, Buffer.from(attribute('sparkle:edSignature'), 'base64')), 'Invalid archive signature');
console.log('Verified signed feed and archive for ' + file);
