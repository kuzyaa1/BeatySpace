const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { chromium } = require(process.env.BEAUTYSPACE_PLAYWRIGHT || 'playwright');
const base = process.argv[2] || 'http://127.0.0.1:5191';
const output = process.argv[3] || '.local/browser';
const desktopOnly = process.env.BEAUTYSPACE_DESKTOP_ONLY === '1';
const accounts = [
  ['client', 'Client123', ['Обзор', 'Записи', 'Счета']],
  ['client2', 'Client234', ['Обзор', 'Записи', 'Счета']],
  ['master', 'Master123', ['Обзор', 'Записи', 'Команда и смены']],
  ['master2', 'Master234', ['Обзор', 'Записи', 'Команда и смены']],
  ['manager', 'Manager123', ['Обзор', 'Записи', 'Команда и смены', 'Каталог', 'Счета', 'Расходы', 'Архив']],
  ['director', 'Director123', ['Финансы']],
  ['admin', 'Admin123', ['Состояние БД', 'Журнал', 'Резервные копии', 'Архив', 'Защита данных']],
];
async function waitEnabled(page, button) {
  await button.waitFor();
  const element = await button.elementHandle();
  try { await page.waitForFunction(node => node && !node.disabled, element); }
  finally { await element.dispose(); }
}

async function settlePage(page, navigation, title, login) {
  await waitEnabled(page, navigation.getByRole('button', { name: title, exact: true }));
  if (title === 'Обзор') await page.getByRole('heading', { name: 'Ближайшие визиты', exact: true }).waitFor();
  if (title === 'Команда и смены') {
    await waitEnabled(page, page.getByRole('button', { name: 'Показать смены', exact: true }));
    if (login === 'manager') await page.locator('.team-card').first().waitFor();
  }
  if (title === 'Расходы') await waitEnabled(page, page.getByRole('button', { name: 'Показать расходы', exact: true }));
  if (title === 'Финансы') await page.getByRole('heading', { name: 'Динамика финансов', exact: true }).waitFor();
  await page.waitForLoadState('networkidle');
}
(async () => {
  await fs.mkdir(output, { recursive: true });
  const browser = await chromium.launch({ headless: true, executablePath: process.env.BEAUTYSPACE_BROWSER || 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe' });
  const errors = [];
  try {
    for (const [login, password, pages] of accounts) {
      const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: 'ru-RU' });
      const page = await context.newPage();
      page.on('pageerror', error => errors.push(error.message));
      page.on('response', response => {
        if (response.status() >= 400 && response.url().includes('/api/') &&
            !(response.status() === 401 && response.url().endsWith('/api/auth/me'))) errors.push(response.status() + ' ' + response.url());
      });
      await page.goto(base);
      if (login === 'client') await page.screenshot({ path: path.join(output, 'login.png') });
      await page.getByLabel('Логин', { exact: true }).fill(login);
      await page.getByLabel('Пароль', { exact: true }).fill(password);
      await page.getByRole('button', { name: 'Войти', exact: true }).click();
      await page.getByRole('button', { name: 'Выйти', exact: true }).waitFor();
      await page.waitForLoadState('networkidle');
      if (['client', 'client2', 'master', 'master2', 'manager'].includes(login)) {
        await page.getByRole('heading', { name: 'Ближайшие визиты', exact: true }).waitFor();
      }
      if (login === 'director') await page.getByRole('heading', { name: 'Динамика финансов', exact: true }).waitFor();
      const navName = login === 'admin' ? 'Разделы администрирования' : 'Разделы';
      const navigation = page.getByRole('navigation', { name: navName, exact: true });
      await settlePage(page, navigation, pages[0], login);
      assert.deepEqual(await navigation.getByRole('button').allTextContents(), pages, login);
      assert.equal(await page.getByRole('alert').count(), 0, login);
      await page.screenshot({ path: path.join(output, login + '.png') });
      for (const title of pages) {
        await navigation.getByRole('button', { name: title, exact: true }).click();
        await settlePage(page, navigation, title, login);
        assert.equal(await page.getByRole('alert').count(), 0, login + ' / ' + title);
        if (desktopOnly) {
          for (const width of [1440, 1280, 1024]) {
            await page.setViewportSize({ width, height: 1000 });
            assert.equal(await page.evaluate(() => document.documentElement.scrollWidth > innerWidth), false,
              'Desktop overflow: ' + login + ' / ' + title + ' / ' + width);
          }
          await page.setViewportSize({ width: 1440, height: 1000 });
          await page.screenshot({ path: path.join(output, login + '-' + pages.indexOf(title) + '.png'), fullPage: true });
        }
        if (login === 'manager' && title === 'Команда и смены') await page.screenshot({ path: path.join(output, 'team.png') });
      }
      if (login === 'director') {
        assert.equal(await page.getByRole('img', { name: 'График выручки и расходов по дням' }).count(), 1);
        const download = page.waitForEvent('download');
        await page.getByRole('button', { name: 'Скачать CSV', exact: true }).click();
        const file = await download;
        assert.match(file.suggestedFilename(), /^BeautySpace_.*\.csv$/);
        await file.saveAs(path.join(output, 'report.csv'));
        const csv = await fs.readFile(path.join(output, 'report.csv'), 'utf8');
        assert.equal(csv.startsWith('\ufeff'), true);
        assert.match(csv, /\d{4}-\d{2}-\d{2};-?\d+,\d{2};-?\d+,\d{2};-?\d+,\d{2}/);
      }
      if (login === 'admin') {
        assert.equal(await page.getByRole('button', { name: 'Пользователи', exact: true }).count(), 0);
        assert.equal(await page.getByRole('button', { name: 'Права ролей', exact: true }).count(), 0);
      }
      if (!desktopOnly && ['client', 'manager', 'director', 'admin'].includes(login)) {
        await page.setViewportSize({ width: 390, height: 844 });
        await navigation.getByRole('button', { name: pages[0], exact: true }).click();
        await settlePage(page, navigation, pages[0], login);
        if (['client', 'manager'].includes(login)) await page.getByRole('heading', { name: 'Ближайшие визиты', exact: true }).waitFor();
        if (login === 'director') await page.getByRole('heading', { name: 'Динамика финансов', exact: true }).waitFor();
        assert.equal(await page.evaluate(() => document.documentElement.scrollWidth > innerWidth), false, 'Mobile overflow for ' + login);
        await page.screenshot({ path: path.join(output, login + '-mobile.png'), fullPage: true });
      }
      await context.close();
    }
    assert.deepEqual(errors, []);
    await fs.writeFile(path.join(output, 'results.json'), JSON.stringify({ passed: true, accounts: 7, mobileRoles: desktopOnly ? 0 : 4, desktopWidths: desktopOnly ? [1440, 1280, 1024] : [1440], csv: true, apiErrors: 0 }, null, 2));
    console.log(desktopOnly ? 'Browser checks passed: seven accounts, all pages at three desktop widths, charts and CSV.' : 'Browser checks passed: seven accounts, all pages, charts, CSV and four mobile layouts.');
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
