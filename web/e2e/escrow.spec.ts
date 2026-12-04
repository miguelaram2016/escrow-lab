import {expect, test, type Page} from '@playwright/test';
import {formatUnits, numberToHex, toFunctionSelector} from 'viem';
import {advance, balance, cfg, dealState, hookRpc, newDeal, nextId, send, type Who} from './helpers';

const sel = (sig: string) => toFunctionSelector(sig);
const action = (page: Page, name: string) => page.locator(`button[data-action="${name}"]`);
const status = (page: Page) => page.getByTestId('deal-status');

async function open(page: Page, id: bigint | number, as: Who = 'buyer') {
  await page.goto('/');
  await expect(page.getByTestId('conn-ok')).toBeVisible();
  await act(page, as);
  await page.getByLabel('Deal ID').fill(String(id));
  await expect(page.getByRole('heading', {name: `Agreement #${id}`})).toBeVisible();
}
async function act(page: Page, as: Who) {
  await page.getByRole('button', {name: as, exact: true}).click();
  await expect(page.locator('.address').filter({hasText: cfg()[as]}).first()).toBeVisible();
}
const usd = (n: bigint) => formatUnits(n, 6);

test.describe('happy paths (every lab from the README, driven through the browser)', () => {
  test('Lab 1: fund -> deliver -> release moves exactly the deposit to the seller', async ({page}) => {
    const sellerBefore = await balance('seller');
    await page.goto('/');
    await expect(page.getByTestId('conn-ok')).toBeVisible();
    await page.getByLabel('Deposit (mUSDC)').fill('100');
    await page.getByRole('button', {name: /Approve & fund escrow/}).click();
    await expect(page.getByTestId('message')).toContainText('funded and confirmed');
    const id = (await nextId()) - 1n;
    await expect(page.getByLabel('Deal ID')).toHaveValue(String(id));
    await expect(status(page)).toContainText('Funded · 100 mUSDC');

    await act(page, 'seller');
    await action(page, 'markDelivered').click();
    await expect(status(page)).toContainText('Delivered');
    await act(page, 'buyer');
    await action(page, 'release').click();
    await expect(status(page)).toContainText('Released');
    await expect(page.getByTestId('tx-status').first()).toHaveText('confirmed');
    expect(await balance('seller') - sellerBefore).toBe(100_000_000n);
    expect((await dealState(id)).state).toBe('Released');
  });

  test('Lab 2: dispute then arbiter splits 40 / 60', async ({page}) => {
    const id = await newDeal({deliver: true});
    const [b0, s0] = [await balance('buyer'), await balance('seller')];
    await open(page, id, 'buyer');
    await action(page, 'dispute').click();
    await expect(status(page)).toContainText('Disputed');
    await act(page, 'arbiter');
    await page.getByLabel('Refund to buyer (mUSDC)').fill('40');
    await action(page, 'resolve').click();
    await expect(status(page)).toContainText('Resolved');
    expect(await balance('buyer') - b0).toBe(40_000_000n);
    expect(await balance('seller') - s0).toBe(60_000_000n);
  });

  test('Lab 3: expired delivery -> anyone refunds the buyer; seller can no longer deliver', async ({page}) => {
    const id = await newDeal({days: 1});
    const before = await balance('buyer');
    await open(page, id, 'seller');
    await expect(action(page, 'markDelivered')).toBeEnabled();
    await expect(action(page, 'refundExpired')).toBeDisabled();
    await advance(86_400);
    await expect(action(page, 'refundExpired')).toBeEnabled();     // simulated against the NEXT block's time
    await expect(action(page, 'markDelivered')).toBeDisabled();
    await act(page, 'arbiter');                                     // a third party triggers it
    await action(page, 'refundExpired').click();
    await expect(status(page)).toContainText('Refunded');
    expect(await balance('buyer') - before).toBe(100_000_000n);
  });

  test('Lab 5: review window elapses -> anyone finalizes to the seller; dispute no longer possible', async ({page}) => {
    const id = await newDeal({deliver: true});
    const before = await balance('seller');
    await open(page, id, 'buyer');
    await expect(action(page, 'dispute')).toBeEnabled();
    await expect(action(page, 'claimAfterReview')).toBeDisabled();
    await advance(2 * 86_400);
    await expect(action(page, 'claimAfterReview')).toBeEnabled();
    await expect(action(page, 'dispute')).toBeDisabled();
    await action(page, 'claimAfterReview').click();
    await expect(status(page)).toContainText('Released');
    expect(await balance('seller') - before).toBe(100_000_000n);
  });

  test('seller cancel refunds the buyer', async ({page}) => {
    const id = await newDeal();
    const before = await balance('buyer');
    await open(page, id, 'seller');
    await action(page, 'cancelBySeller').click();
    await expect(status(page)).toContainText('Refunded');
    expect(await balance('buyer') - before).toBe(100_000_000n);
  });
});

test.describe('role guards and account switching', () => {
  test('actions are disabled with the contract\'s own reason when the role is wrong', async ({page}) => {
    const id = await newDeal({deliver: true});
    await open(page, id, 'seller');
    await expect(action(page, 'release')).toBeDisabled();
    await expect(page.locator('.act').filter({has: action(page, 'release')})).toContainText('Unauthorized');
    await expect(action(page, 'resolve')).toBeDisabled();
    await act(page, 'buyer');
    await expect(action(page, 'markDelivered')).toBeDisabled();
    await expect(action(page, 'release')).toBeEnabled();
    await act(page, 'arbiter');
    await expect(action(page, 'release')).toBeDisabled();
    await expect(action(page, 'dispute')).toBeDisabled();
    expect((await dealState(id)).state).toBe('Delivered'); // nothing was sent
  });

  test('switching accounts swaps balance and address and never shows another role\'s data', async ({page}) => {
    await open(page, 1, 'buyer');
    const buyerBal = await page.getByTestId('balance').innerText();
    await act(page, 'seller');
    await expect(page.getByTestId('balance')).toHaveText(`${usd(await balance('seller'))} mUSDC`);
    await expect(page.getByTestId('balance')).not.toHaveText(buyerBal);
    await act(page, 'arbiter');
    await expect(page.getByTestId('balance')).toHaveText(`${usd(await balance('arbiter'))} mUSDC`);
  });

  test('only the buyer can fund; the fund button is disabled for other roles', async ({page}) => {
    await open(page, 1, 'seller');
    await expect(page.getByRole('button', {name: /Approve & fund escrow/})).toBeDisabled();
  });
});

test.describe('failure handling', () => {
  test('wallet rejection: user sees "rejected", nothing changes on-chain', async ({page}) => {
    const id = await newDeal();
    await open(page, id, 'seller');
    const off = await hookRpc(page, r => r.method === 'eth_sendTransaction' ? {error: {code: 4001, message: 'User rejected the request.'}} : 'continue');
    await action(page, 'markDelivered').click();
    await expect(page.getByTestId('message')).toContainText('rejected');
    expect((await dealState(id)).state).toBe('Funded');
    await off();
    await action(page, 'markDelivered').click(); // retry works
    await expect(status(page)).toContainText('Delivered');
  });

  test('stale UI + on-chain revert: a mined, reverted tx is reported as reverted and funds do not move', async ({page}) => {
    const id = await newDeal({deliver: true});
    await open(page, id, 'buyer');
    // Force the browser's simulations of release() to look fine so the stale button stays clickable.
    await hookRpc(page, r => r.method === 'eth_call' && String(r.params[0]?.data).startsWith(sel('release(uint256)')) ? {result: '0x'} : 'continue');
    await expect(action(page, 'release')).toBeEnabled();
    await send('seller', 'cancelBySeller', [id]);                  // state changes underneath the page
    const before = await balance('seller');
    await action(page, 'release').click();
    await expect(page.getByTestId('message')).toContainText('reverted on-chain');
    await expect(page.getByTestId('tx-status').first()).toHaveText('reverted');
    expect((await dealState(id)).state).toBe('Refunded');
    expect(await balance('seller')).toBe(before);
  });

  test('stale UI without the hook: pre-send simulation blocks the doomed transaction', async ({page}) => {
    const id = await newDeal({deliver: true});
    await open(page, id, 'buyer');
    await hookRpc(page, async r => { // hold the poll so the page cannot notice the change first
      if (r.method === 'eth_call' && String(r.params[0]?.data).startsWith(sel('deals(uint256)'))) return {delayMs: 4000};
      return 'continue';
    });
    await expect(action(page, 'release')).toBeEnabled();
    await send('seller', 'cancelBySeller', [id]);
    await action(page, 'release').click();
    await expect(page.getByTestId('message')).toContainText('Not sent: Wrong state');
    expect(await balance('escrow')).toBeGreaterThanOrEqual(0n);
  });

  test('RPC outage: banner shown, actions locked, recovers automatically', async ({page}) => {
    const id = await newDeal({deliver: true});
    await open(page, id, 'buyer');
    await expect(status(page)).toContainText('Delivered');        // have real state on screen before the outage (slower browsers race otherwise)
    const off = await hookRpc(page, () => 'abort');
    await expect(page.getByTestId('conn')).toContainText('Cannot reach the local RPC');
    await expect(action(page, 'release')).toBeDisabled();
    await expect(page.getByRole('button', {name: /Approve & fund escrow/})).toBeDisabled();
    await off();
    await expect(page.getByTestId('conn-ok')).toBeVisible();
    await expect(action(page, 'release')).toBeEnabled();
  });

  test('wrong network: refuses to act and says which chain it found', async ({page}) => {
    const id = await newDeal({deliver: true});
    await open(page, id, 'buyer');
    const off = await hookRpc(page, r => r.method === 'eth_chainId' ? {result: '0x1'} : 'continue');
    await expect(page.getByTestId('conn')).toContainText('Wrong network: chain 1');
    await expect(action(page, 'release')).toBeDisabled();
    await off();
    await expect(page.getByTestId('conn-ok')).toBeVisible();
  });

  test('invalid form input is rejected before anything is sent', async ({page}) => {
    await page.goto('/');
    await expect(page.getByTestId('conn-ok')).toBeVisible();
    const n = await nextId();
    await page.getByLabel('Deposit (mUSDC)').fill('1.2345678');
    await page.getByRole('button', {name: /Approve & fund escrow/}).click();
    await expect(page.getByTestId('message')).toContainText('at most six decimals');
    await page.getByLabel('Deposit (mUSDC)').fill('100');
    await page.getByLabel('Delivery window (days)').fill('0');
    await page.getByRole('button', {name: /Approve & fund escrow/}).click();
    await expect(page.getByTestId('message')).toContainText('1–365 days');
    expect(await nextId()).toBe(n);
  });

  test('bad deal id shows a clear error and no stale deal', async ({page}) => {
    await open(page, 1, 'buyer');
    await page.getByLabel('Deal ID').fill('abc');
    await expect(page.getByTestId('problem')).toContainText('positive whole-number');
    await page.getByLabel('Deal ID').fill('99999');
    await expect(status(page)).toContainText('No agreement with this ID');
  });
});

test.describe('concurrency and reload behaviour', () => {
  test('double-clicking "fund" creates exactly one agreement', async ({page}) => {
    await page.goto('/');
    await expect(page.getByTestId('conn-ok')).toBeVisible();
    const n = await nextId();
    await page.getByRole('button', {name: /Approve & fund escrow/}).dblclick();
    await expect(page.getByTestId('message')).toContainText('funded and confirmed');
    await page.waitForTimeout(1500);
    expect(await nextId()).toBe(n + 1n);
  });

  test('double-clicking an action sends one transaction', async ({page}) => {
    const id = await newDeal();
    await open(page, id, 'seller');
    await action(page, 'markDelivered').dblclick();
    await expect(status(page)).toContainText('Delivered');
    await expect(page.locator('[data-testid="txs"] li', {hasText: 'Mark delivered'})).toHaveCount(1);
  });

  test('reload while a transaction is pending resumes tracking and reaches confirmed', async ({page}) => {
    const id = await newDeal();
    await open(page, id, 'seller');
    let gated = true;
    await hookRpc(page, r => (gated && r.method === 'eth_getTransactionReceipt' ? {result: null} : 'continue'));
    await action(page, 'markDelivered').click();
    await expect(page.getByTestId('tx-status').first()).toHaveText('pending');
    await page.reload();
    await expect(page.getByTestId('tx-status').first()).toHaveText('pending'); // restored from localStorage
    gated = false;
    await expect(page.getByTestId('tx-status').first()).toHaveText('confirmed');
    expect((await dealState(id)).state).toBe('Delivered');
  });

  test('out-of-order replies: a slow answer for deal A never overwrites deal B', async ({page}) => {
    const a = await newDeal({amount: 111_000_000n});
    const b = await newDeal({amount: 222_000_000n});
    await open(page, b, 'buyer');
    await expect(status(page)).toContainText('222 mUSDC');
    const slowA = numberToHex(a, {size: 32}).slice(2);
    await hookRpc(page, r => (r.method === 'eth_call' && String(r.params[0]?.data).startsWith(sel('deals(uint256)')) && String(r.params[0]?.data).endsWith(slowA) ? {delayMs: 3000} : 'continue'));
    await page.getByLabel('Deal ID').fill(String(a));
    await page.getByLabel('Deal ID').fill(String(b));
    // Sample the screen throughout the window in which A's late reply lands: it must never show A's data.
    const seen = new Set<string>();
    for (let i = 0; i < 50; i++) { seen.add(await status(page).innerText()); await page.waitForTimeout(100); }
    expect([...seen].filter(t => t.includes('111'))).toEqual([]);
    await expect(page.getByRole('heading', {name: `Agreement #${b}`})).toBeVisible();
    await expect(status(page)).toContainText('222 mUSDC');
  });

  test('state changed by someone else appears without a manual refresh', async ({page}) => {
    const id = await newDeal();
    await open(page, id, 'buyer');
    await expect(status(page)).toContainText('Funded');
    await send('seller', 'markDelivered', [id]);
    await expect(status(page)).toContainText('Delivered');
  });
});
