// NODE_PATH=<puppeteer-core location> node scripts/verify-character-gaze.cjs [output directory]
// Real pointer events, 2x screenshots and per-animation-frame invariants; no ?look or synthetic state.
const puppeteer = require('puppeteer-core');
const fs = require('node:fs');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const assert = require('node:assert/strict');
const out = path.resolve(process.argv[2] || '/tmp/oh-my-grid-gaze-qa');
fs.mkdirSync(out, { recursive: true });
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const characters = ['hoodie', 'sweater', 'rei', 'cindy', 'jini', 'toynbee'];
(async () => {
  const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--allow-file-access-from-files'] });
  try {
    for (const id of characters) {
      const page = await browser.newPage();
      const errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.setViewport({ width: 760, height: 760, deviceScaleFactor: 2 });
      await page.goto(pathToFileURL(path.resolve('assets/character-preview.html')).href + '?char=' + id);
      await page.waitForFunction(() => state.time > 0.1);
      await page.evaluate(() => {
        window.samples = [];
        function sample() {
          const L = layout(), p = POSES[state.pose.shown];
          const offsets = L.eyes.map(e => [e.x - p.eyes[e.side].pos[0], e.y - p.eyes[e.side].pos[1]]);
          samples.push({ t: state.time, pose: state.pose.shown, open: state.eyeOpen, offsets, pointer: state.pointer });
          requestAnimationFrame(sample);
        }
        requestAnimationFrame(sample);
      });
      const box = await page.$eval('#c', e => { const r = e.getBoundingClientRect(); return {x:r.x,y:r.y,width:r.width,height:r.height}; });
      const cy = box.y + box.height * await page.evaluate(() => HEAD.top + HEAD.size * 0.62), cx = box.x + box.width / 2;
      const directions = [['up-left',-1,-1],['up',0,-1],['up-right',1,-1],['left',-1,0],['center',0,0],['right',1,0],['down-left',-1,1],['down',0,1],['down-right',1,1]];
      for (const [name,x,y] of directions) {
        await page.mouse.move(cx + 220*x, cy + 220*y);
        await sleep(450);
        assert.equal(await page.evaluate(() => state.pose.shown), name, `${id}: ${name}`);
        await page.screenshot({path:path.join(out,`${id}-${name}.png`),clip:box});
      }
      // Continuous circle, horizontal and vertical sweeps; keep captures of transitions too.
      for (const motion of ['circle','horizontal','vertical']) {
        for (let i=0;i<=32;i++) {
          const a=i/32*Math.PI*2, k=-240+i/32*480;
          await page.mouse.move(cx+(motion==='circle'?220*Math.cos(a):motion==='horizontal'?k:0), cy+(motion==='circle'?220*Math.sin(a):motion==='vertical'?k:0));
          await sleep(28);
          if (i%4===0) await page.screenshot({path:path.join(out,`${id}-${motion}-${i}.png`),clip:box});
        }
      }
      const samples=await page.evaluate(() => samples);
      let swaps=0;
      samples.forEach((s,i) => {
        assert.ok(Math.abs(s.offsets[0][0]-s.offsets[1][0])<1e-8 && Math.abs(s.offsets[0][1]-s.offsets[1][1])<1e-8,`${id}: eyes separated`);
        if(i && s.pose!==samples[i-1].pose) { swaps++; assert.ok(s.open<=0.12,`${id}: open-eye swap ${s.open}`); }
      });
      assert.ok(swaps>=12,`${id}: insufficient motion coverage`);
      await page.emulateMediaFeatures([{name:'prefers-reduced-motion',value:'reduce'}]);
      await page.mouse.move(cx,cy-220); await sleep(80);
      assert.equal(await page.evaluate(() => state.eyeOpen),1);
      assert.equal(await page.evaluate(() => state.pose.shown),'up');
      // Frame stalls must not skip the closed interval and indefinitely postpone a turn.
      await page.emulateMediaFeatures([{name:'prefers-reduced-motion',value:'no-preference'}]);
      const slowResult = await page.evaluate(() => {
        state.pointer = {x: -1, y: HEAD.top + HEAD.size * 0.62};
        const swaps = [];
        for (let i=0;i<30;i++) {
          const before = state.pose.shown;
          update(0.05);
          if (before !== state.pose.shown) swaps.push(state.eyeOpen);
        }
        return {pose: state.pose.shown, swaps};
      });
      assert.equal(slowResult.pose,'left');
      assert.ok(slowResult.swaps.length > 0 && slowResult.swaps.every(open => open <= 0.12));
      assert.deepEqual(errors,[]);
      fs.writeFileSync(path.join(out,`${id}.json`),JSON.stringify(samples));
      console.log(`${id}: ${samples.length} frames, ${swaps} closed-eye swaps; 9 directions, shared eye offset, reduced motion passed`);
      await page.close();
    }
  } finally { await browser.close(); }
})().catch(e=>{console.error(e);process.exitCode=1;});
