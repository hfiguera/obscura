// Render the same diagrams for social previews, print and reduced motion.
// From this directory run "node render.cjs" with Playwright and Chromium installed.
const { chromium } = require('playwright');
const fs = require('node:fs');
const path = require('node:path');

const blog = path.resolve(__dirname, '../..');
const read = file => fs.readFileSync(path.join(blog, file), 'utf8');
const figures = [
  [path.basename(__dirname), 'score-and-coverage', 'The scores switch places',
    'Character F1 across 1,727 chats, with and without dates.',
    'PrivacyBench+ · Each engine hid the same labeled characters in both runs.'],
  ['account-number', 'account-number', 'What happens to Friday?',
    'One message, three ways to redact it with Presidio.',
    'Presidio 2.2.366 · Invented example outside the benchmark.']
];

async function render() {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 960, height: 600 }, deviceScaleFactor: 1.5 });
    const phone = await browser.newPage({ viewport: { width: 380, height: 900 }, deviceScaleFactor: 2 });
    for (const [scene, output, title, subtitle, note] of figures) {
      const svg = read('scenes/' + scene + '.html');
      await page.setContent(`<!doctype html><meta charset="utf-8"><style>
        ${read('site.css')}
        ${read('request-scene.css')}
        .request-scene { margin: 0; height: 600px; border-radius: 0; }
        h1 { padding: 25px 36px 0; margin: 0; font-size: 35px; line-height: 44px; letter-spacing: -.025em; }
        p { margin: 2px 36px 8px; color: var(--scene-muted); font-size: 17px; }
        .note { margin-top: 0; font-size: 15px; }
      </style><div class="request-scene">
        <h1>${title}</h1><p>${subtitle}</p>${svg}<p class="note">${note}</p>
      </div>`);
      await page.evaluate(() => document.fonts.ready);
      if (await page.locator('.note').evaluate(el => el.getBoundingClientRect().bottom > 600)) {
        throw Error('Caption exceeds the canvas');
      }
      await page.screenshot({ path: path.join(__dirname, output + '.png') });

      await phone.setContent(`<!doctype html><meta charset="utf-8"><style>
        ${read('site.css')}
        ${read('request-scene.css')}
        .request-scene { margin: 0; border-radius: 0; }
        h1 { padding: 22px 22px 0; margin: 0; font-size: 25px; line-height: 1.2; }
        p { min-height: 45px; margin: 10px 22px 14px; color: var(--scene-muted); font-size: 16px; line-height: 1.4; }
        .note { margin: 0; min-height: 64px; padding: 0 22px 22px; font-size: 15px; }
      </style><div class="request-scene">
        <h1>${title}</h1><p>${subtitle}</p>${svg}<p class="note">${note}</p>
      </div>`);
      await phone.locator('.request-scene').screenshot({ path: path.join(__dirname, output + '-mobile.png') });
    }
  } finally {
    await browser.close();
  }
}

render();
