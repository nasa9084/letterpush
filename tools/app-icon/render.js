// Renders light/dark/tinted.svg (from make_svgs.py) into the AppIcon asset catalog with Chromium.
// Usage: node tools/app-icon/render.js <dir with the SVGs>   (needs the playwright package)
const { chromium } = require('playwright');
const path = require('path');
const dir = path.resolve(process.argv[2]);
const out = path.resolve(__dirname, '../../Sources/Assets.xcassets/AppIcon.appiconset');
const files = { light: 'AppIcon.png', dark: 'AppIcon-Dark.png', tinted: 'AppIcon-Tinted.png' };
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1024, height: 1024 } });
  for (const [name, file] of Object.entries(files)) {
    await page.goto('file://' + path.join(dir, name + '.svg'));
    await page.screenshot({ path: path.join(out, file), omitBackground: false });
  }
  await browser.close();
})();
