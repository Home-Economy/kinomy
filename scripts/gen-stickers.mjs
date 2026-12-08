// Generates the store sticker masters with Codex CLI's image generation.
//   node scripts/gen-stickers.mjs [--only id,id] [--jobs N]
// For each catalog id without a master (or each --only id), asks Codex for one
// sticker in Bo's style, using Bo and the approved ice cream as references, and
// copies the result to assets/stickers/<id>.png. Codex can't write into the repo
// from `exec`, so the new file is found in ~/.codex/generated_images instead.
// Always rewrites assets/stickers/contact-sheet.png (gitignored) for review.
// Then run scripts/sticker-assets.mjs to build the app images.
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { copyFile, mkdtemp, readFile, readdir, rm, stat } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const sharp = createRequire(path.join(root, 'server/package.json'))('sharp');
const dir = path.join(root, 'assets/stickers');
const generated = path.join(os.homedir(), '.codex/generated_images');
const refs = [path.join(root, 'assets/bo/saving.png'), path.join(dir, 'ice-cream.png')];

const SUBJECTS = {
  'ice-cream': 'an ice cream cone with two scoops, vanilla on top of strawberry',
  candy: 'a single wrapped candy with twisted wrapper ends, striped pink and white',
  chocolate: 'a chocolate bar with its golden foil wrapper peeled back, one square snapped off',
  lollipop: 'a big round swirl lollipop on a white stick',
  cookie: 'a round chocolate chip cookie',
  donut: 'a donut with pink frosting and rainbow sprinkles',
  cake: 'a slice of layered birthday cake with a cherry on top',
  popcorn: 'a red and white striped popcorn bucket overflowing with popcorn',
  soda: 'a paper soda cup with a lid and a bendy straw',
  boba: 'a boba milk tea cup with a fat straw and tapioca pearls at the bottom',
  juice: 'a small juice box with a straw and an orange on the label',
  'hot-chocolate': 'a mug of hot chocolate with whipped cream and two marshmallows, a little steam',
  milkshake: 'a tall milkshake glass with whipped cream, a cherry and a striped straw',
  pizza: 'a single slice of pepperoni pizza with a cheese drip',
  burger: 'a cheeseburger with lettuce and tomato in a sesame bun',
  fries: 'a red carton of french fries',
  taco: 'a crunchy taco with lettuce, tomato and cheese',
  tv: 'a retro TV on little legs with a cheerful blue screen',
  'video-game': 'a game controller with a d-pad and colorful buttons',
  tablet: 'a tablet with a colorful app grid on its screen',
  phone: 'a smartphone with a colorful screen',
  movie: 'a movie clapperboard',
  ticket: 'a pair of admission tickets with a star printed on them',
  trip: 'a small rounded blue car',
  park: 'a playground slide with a little tree beside it',
  sleepover: 'a sleeping bag rolled out with a pillow and a flashlight',
  'friend-over': 'two pairs of small colorful sneakers side by side on a welcome mat with a heart on it',
  toy: 'a teddy bear sitting down',
  book: 'a small stack of colorful books',
  gift: 'a wrapped gift box with a big bow',
  ball: 'a soccer ball',
  art: 'a paint palette with a brush and crayons',
  star: 'a big shiny gold star',
  'stay-up-late': 'a crescent moon wearing a night cap, with a small star',
  'sleep-in': 'a cozy bed with a fluffy pillow and a blanket, with small Z letters above it',
  'skip-chore': 'a golden pass card with a star stamp, no writing',
  'pick-dinner': 'a dinner plate with a fork and knife on either side',
  cupcake: 'a cupcake with swirly pink frosting and sprinkles',
  chips: 'an open bag of potato chips with a few chips spilling out, plain bag with no writing',
  slushie: 'a cup of icy blue and red slushie with a dome lid and a straw',
  pancakes: 'a stack of pancakes with a pat of butter and syrup dripping down',
  'extra-time': 'an hourglass with golden sand and a small plus sign sparkle beside it',
  headphones: 'a pair of chunky over-ear headphones',
  'game-coins': 'a small pile of shiny gold game coins with star symbols on them',
  'gift-card': 'a colorful gift card with a ribbon bow on its corner, no writing',
  arcade: 'a retro arcade cabinet with a joystick and glowing screen',
  bowling: 'a bowling ball next to two white bowling pins',
  pool: 'a striped swim ring floating on a little splash of water',
  mall: 'two colorful shopping bags with handles',
  blocks: 'a small stack of colorful toy building bricks',
  'trading-cards': 'a fanned-out hand of three colorful trading cards with star symbols, no writing',
  slime: 'a small open tub of glittery green slime with a blob stretching out',
  bike: 'a small kids bicycle with a basket',
  'nail-polish': 'a bottle of pink nail polish with a few sparkles',
  'front-seat': 'a car front seat with a seatbelt',
  'pick-music': 'two musical notes with a few sparkles',
  'skip-veggies': 'a broccoli floret with a small red no symbol beside it',
};

const prompt = (subject) => 'Use your image generation tool. Attached are two reference images from our app: '
  + 'Bo the bull and an ice cream sticker. Generate ONE new sticker in exactly the same art style as both '
  + '(thick dark-brown outline, soft cel shading, warm saturated colors, cute rounded shapes, no text, '
  + 'no characters, no animals, no faces) showing: ' + subject + '. Centered, filling about 80% of the frame, '
  + 'fully transparent background, square. Do not write any files; just generate the image.';

const exists = (p) => stat(p).then(() => true, () => false);

async function listGenerated() {
  const out = new Set();
  if (!(await exists(generated))) return out;
  for (const session of await readdir(generated)) {
    const sdir = path.join(generated, session);
    if (!(await stat(sdir)).isDirectory()) continue;
    for (const f of await readdir(sdir)) if (f.endsWith('.png')) out.add(path.join(sdir, f));
  }
  return out;
}

function codex(subject, cwd) {
  return new Promise((resolve) => {
    const args = ['exec', '--skip-git-repo-check', '-C', cwd, ...refs.map((r) => `--image=${r}`), '-'];
    const child = spawn('codex', args, { stdio: ['pipe', 'pipe', 'pipe'] });
    let log = '';
    child.stdout.on('data', (d) => { log += d; });
    child.stderr.on('data', (d) => { log += d; });
    child.on('close', (code) => resolve({ code, log }));
    child.stdin.end(prompt(subject));
  });
}

// Codex sessions run concurrently, so a new file belongs to the run whose own
// session id appears in its log ("session id: <uuid>"), else to the only new file.
async function generate(id) {
  const before = await listGenerated();
  const cwd = await mkdtemp(path.join(os.tmpdir(), `sticker-${id}-`));
  const { log } = await codex(SUBJECTS[id], cwd);
  await rm(cwd, { recursive: true, force: true });
  const fresh = [...await listGenerated()].filter((f) => !before.has(f));
  const session = log.match(/session id:\s*([0-9a-f-]{36})/i)?.[1];
  const mine = fresh.filter((f) => (session ? f.includes(session) : true));
  if (mine.length === 0) {
    console.error(`✗ ${id}: no image generated`);
    return false;
  }
  await copyFile(mine.sort().at(-1), path.join(dir, `${id}.png`));
  console.log(`✓ ${id}`);
  return true;
}

async function contactSheet(catalog) {
  const CELL = 200; const LABEL = 28; const COLS = 6;
  const rows = Math.ceil(catalog.length / COLS);
  const tiles = [];
  for (const [i, s] of catalog.entries()) {
    const left = (i % COLS) * CELL; const top = Math.floor(i / COLS) * (CELL + LABEL);
    const file = path.join(dir, `${s.id}.png`);
    if (await exists(file)) {
      tiles.push({ input: await sharp(file).resize(CELL - 20, CELL - 20, { fit: 'contain', background: '#0000' }).toBuffer(), left: left + 10, top: top + 10 });
    }
    const text = `<svg width="${CELL}" height="${LABEL}"><text x="50%" y="18" font-family="Helvetica" font-size="15" text-anchor="middle" fill="#101b36">${s.id}</text></svg>`;
    tiles.push({ input: Buffer.from(text), left, top: top + CELL });
  }
  await sharp({ create: { width: COLS * CELL, height: rows * (CELL + LABEL), channels: 4, background: '#fff3d6' } })
    .composite(tiles).png().toFile(path.join(dir, 'contact-sheet.png'));
}

async function main() {
  const argv = process.argv.slice(2);
  const flag = (name) => { const i = argv.indexOf(name); return i >= 0 ? argv[i + 1] : null; };
  const catalog = JSON.parse(await readFile(path.join(dir, 'catalog.json'), 'utf8'));
  const only = flag('--only')?.split(',').map((s) => s.trim()).filter(Boolean);
  const jobs = Math.max(1, Number(flag('--jobs') ?? 3));

  for (const s of catalog) if (!SUBJECTS[s.id]) throw new Error(`No subject for ${s.id}`);
  const todo = [];
  for (const s of catalog) {
    if (only ? only.includes(s.id) : !(await exists(path.join(dir, `${s.id}.png`)))) todo.push(s.id);
  }

  const failed = [];
  const queue = [...todo];
  await Promise.all(Array.from({ length: Math.min(jobs, queue.length) }, async () => {
    while (queue.length) {
      const id = queue.shift();
      if (!(await generate(id))) failed.push(id);
    }
  }));

  await contactSheet(catalog);
  console.log(`Generated ${todo.length - failed.length}/${todo.length}. Contact sheet: assets/stickers/contact-sheet.png`);
  if (failed.length) console.log(`Failed: ${failed.join(',')}`);
}

main().catch((err) => { console.error(err); process.exit(1); });
