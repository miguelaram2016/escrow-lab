import {readFileSync} from 'node:fs';
import {join} from 'node:path';
import type {Page, Route} from '@playwright/test';
import {createPublicClient, createWalletClient, http, keccak256, parseAbi, toHex, type Address} from 'viem';
import {foundry} from 'viem/chains';

export const RPC = 'http://127.0.0.1:8546';
export type Who = 'buyer' | 'seller' | 'arbiter';

const abi = parseAbi([
  'function create(address,address,uint256,uint64,bytes32) returns (uint256)',
  'function deals(uint256) view returns (address,address,address,uint256,uint64,uint64,bytes32,uint8)',
  'function nextId() view returns (uint256)',
  'function markDelivered(uint256)', 'function release(uint256)', 'function refundExpired(uint256)',
  'function claimAfterReview(uint256)', 'function cancelBySeller(uint256)', 'function dispute(uint256)', 'function resolve(uint256,uint256)',
]);
const tokenAbi = parseAbi(['function balanceOf(address) view returns (uint256)', 'function approve(address,uint256) returns (bool)']);

export const STATES = ['None', 'Funded', 'Delivered', 'Disputed', 'Released', 'Refunded', 'Resolved'] as const;
export const pub = createPublicClient({chain: foundry, transport: http(RPC)});
const wallet = (a: Address) => createWalletClient({account: a, chain: foundry, transport: http(RPC)});

export function cfg() { // read lazily: the file is written by the webServer after test files load
  const env = Object.fromEntries(readFileSync(join(__dirname, '..', '.e2e', 'env'), 'utf8').split('\n').filter(Boolean).map(l => l.split('=')));
  return {token: env.NEXT_PUBLIC_TOKEN as Address, escrow: env.NEXT_PUBLIC_ESCROW as Address, buyer: env.NEXT_PUBLIC_BUYER as Address, seller: env.NEXT_PUBLIC_SELLER as Address, arbiter: env.NEXT_PUBLIC_ARBITER as Address};
}

/** Send a real transaction from an unlocked Anvil account and return the receipt (asserting success by default). */
export async function send(who: Who, fn: string, args: unknown[], opts: {allowRevert?: boolean} = {}) {
  const c = cfg();
  const hash = await wallet(c[who]).writeContract({address: c.escrow, abi, functionName: fn, args} as never);
  const r = await pub.waitForTransactionReceipt({hash});
  if (!opts.allowRevert && r.status !== 'success') throw new Error(`${fn} reverted unexpectedly`);
  return r;
}

export async function balance(who: Who | 'escrow'): Promise<bigint> {
  const c = cfg();
  return pub.readContract({address: c.token, abi: tokenAbi, functionName: 'balanceOf', args: [c[who]]});
}
export async function dealState(id: bigint) {
  const d = await pub.readContract({address: cfg().escrow, abi, functionName: 'deals', args: [id]});
  return {state: STATES[d[7]], amount: d[3], deliveryDeadline: d[4], reviewDeadline: d[5]};
}
export const nextId = () => pub.readContract({address: cfg().escrow, abi, functionName: 'nextId'});

/** Fund a deal directly on-chain as the buyer (used to set up scenarios quickly). */
export async function newDeal(o: {amount?: bigint; days?: number; deliver?: boolean; label?: string} = {}) {
  const c = cfg();
  const amount = o.amount ?? 100_000_000n;
  const ts = (await pub.getBlock()).timestamp;
  const approve = await wallet(c.buyer).writeContract({address: c.token, abi: tokenAbi, functionName: 'approve', args: [c.escrow, amount]});
  await pub.waitForTransactionReceipt({hash: approve});
  const id = await nextId();
  await send('buyer', 'create', [c.seller, c.arbiter, amount, ts + BigInt((o.days ?? 7) * 86400), keccak256(toHex(o.label ?? `terms-${id}`))]);
  if (o.deliver) await send('seller', 'markDelivered', [id]);
  return id;
}

/** Move the local chain clock. mine=false leaves the new time visible only to the *next* block. */
export async function advance(seconds: number, mine = true) {
  await pub.request({method: 'evm_increaseTime', params: [seconds]} as never);
  if (mine) await pub.request({method: 'evm_mine', params: []} as never);
}

type RpcReq = {method: string; params: any[]; id: number};
type Decision = 'continue' | 'abort' | {result?: unknown; error?: {code: number; message: string}} | {delayMs: number};
const CORS = {'access-control-allow-origin': '*', 'access-control-allow-headers': '*'};

/** Intercept the browser's JSON-RPC traffic to the e2e Anvil. Returns a function that removes the hook. */
export async function hookRpc(page: Page, decide: (r: RpcReq) => Decision | Promise<Decision>) {
  const pattern = /127\.0\.0\.1:8546/;
  const handler = async (route: Route) => {
    const req = route.request();
    if (req.method() !== 'POST') return route.continue();
    const body = req.postDataJSON() as RpcReq;
    if (Array.isArray(body)) return route.continue();
    const d = await decide(body);
    if (d === 'continue') return route.continue();
    if (d === 'abort') return route.abort('connectionrefused');
    if ('delayMs' in d) { await new Promise(r => setTimeout(r, d.delayMs)); return route.continue(); }
    return route.fulfill({status: 200, headers: CORS, contentType: 'application/json', body: JSON.stringify({jsonrpc: '2.0', id: body.id, ...d})});
  };
  await page.route(pattern, handler);
  return () => page.unroute(pattern, handler);
}
