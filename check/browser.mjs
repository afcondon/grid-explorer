// Headless Chrome for the page checks (page.mjs, stepper.mjs).
//
// Ubuntu 23.10 and later restrict unprivileged user namespaces with
// AppArmor, and Chrome then refuses to start: "No usable sandbox!" (stock
// Ubuntu 24.04, GitHub's ubuntu-latest included). There, and only there, it
// is started again with --no-sandbox, and says so. The checks open nothing
// but pages served from this repository on 127.0.0.1.

import puppeteer from 'puppeteer-core';

export async function launch(executablePath) {
  try {
    return await puppeteer.launch({ executablePath, headless: true });
  } catch (err) {
    if (!/No usable sandbox/.test(String(err?.message))) throw err;
    console.log('note  Chrome has no usable sandbox here (AppArmor\'s user-namespace restriction); started with --no-sandbox');
    return puppeteer.launch({ executablePath, headless: true, args: ['--no-sandbox'] });
  }
}
