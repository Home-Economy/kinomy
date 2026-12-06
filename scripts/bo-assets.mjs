// Builds the Bo the bull art for every client from the masters in assets/bo.
//   node scripts/bo-assets.mjs
// Writes web/public/bo/*.webp, the iOS bo-<pose> image sets and the Android
// bo_<pose> drawables. "peeking" (Bo's head) is cropped from the cheer pose.
import { createRequire } from 'node:module';
import { mkdir, readdir, rm, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const sharp = createRequire(path.join(root, 'server/package.json'))('sharp');

const masters = path.join(root, 'assets/bo');
const webDir = path.join(root, 'web/public/bo');
const iosDir = path.join(root, 'ios/Kinomy/Resources/Assets.xcassets');
const androidDir = path.join(root, 'android/app/src/main/res/drawable-nodpi');

// Largest on-screen size is ~140pt/dp, so 480px covers 3x screens.
const WEB_PX = 512;
const APP_PX = 480;

async function load(pose) {
  if (pose !== 'peeking') return sharp(path.join(masters, `${pose}.png`)).toBuffer();
  // Head and shoulders, down to just under the chin (the arrow tip shows).
  const bust = await sharp(path.join(masters, 'cheer.png'))
    .extract({ left: 0, top: 0, width: 1254, height: 650 }).toBuffer();
  return sharp(bust).trim().toBuffer();
}

async function main() {
  const poses = (await readdir(masters)).filter((f) => f.endsWith('.png')).map((f) => f.slice(0, -4));
  poses.push('peeking');

  await rm(webDir, { recursive: true, force: true });
  await Promise.all([webDir, androidDir].map((d) => mkdir(d, { recursive: true })));

  for (const pose of poses.sort()) {
    const src = await load(pose);
    const fit = (px) => sharp(src).resize(px, px, { fit: 'inside', withoutEnlargement: true });

    await fit(WEB_PX).webp({ quality: 88, alphaQuality: 100, effort: 6 }).toFile(path.join(webDir, `${pose}.webp`));
    await fit(APP_PX).webp({ quality: 88, alphaQuality: 100, effort: 6 }).toFile(path.join(androidDir, `bo_${pose}.webp`));

    const set = path.join(iosDir, `bo-${pose}.imageset`);
    await rm(set, { recursive: true, force: true });
    await mkdir(set);
    await fit(APP_PX).png({ compressionLevel: 9, palette: true, quality: 95 }).toFile(path.join(set, `bo-${pose}.png`));
    await writeFile(path.join(set, 'Contents.json'), `${JSON.stringify({
      images: [{ filename: `bo-${pose}.png`, idiom: 'universal' }],
      info: { author: 'xcode', version: 1 },
    }, null, 2)}\n`);
  }

  // Square favicon: Bo's head centred on a transparent tile.
  const head = await load('peeking');
  await sharp(head).resize(180, 180, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 } })
    .png({ compressionLevel: 9 }).toFile(path.join(root, 'web/public/bo-icon.png'));

  console.log(`Built ${poses.length} poses: ${poses.join(', ')}`);
}

main().catch((err) => { console.error(err); process.exit(1); });
