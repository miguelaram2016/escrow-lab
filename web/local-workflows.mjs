import { readFileSync } from 'node:fs';
import { createPublicClient, createWalletClient, http, parseAbi, keccak256, toHex } from 'viem';
import { foundry } from 'viem/chains';
import assert from 'node:assert/strict';

// Reads the addresses scripts/deploy.sh wrote (default web/.env.local; override with ENV_FILE). Disposable chain only: this moves the chain clock.
const env = Object.fromEntries(readFileSync(process.env.ENV_FILE ?? new URL('./.env.local', import.meta.url), 'utf8').split('\n').filter(Boolean).map(l => l.split('=')));
const d = {token: env.NEXT_PUBLIC_TOKEN, escrow: env.NEXT_PUBLIC_ESCROW, buyer: env.NEXT_PUBLIC_BUYER, seller: env.NEXT_PUBLIC_SELLER, arbiter: env.NEXT_PUBLIC_ARBITER};
const url = env.NEXT_PUBLIC_RPC_URL;
if (!/^http:\/\/(127\.0\.0\.1|localhost):/.test(url)) throw new Error('Refusing non-loopback RPC ' + url);
const publicClient = createPublicClient({ chain: foundry, transport: http(url) });
const wallet = (account) => createWalletClient({ account, chain: foundry, transport: http(url) });
const escrowAbi = parseAbi([
  'function nextId() view returns (uint256)',
  'function create(address,address,uint256,uint64,bytes32) returns (uint256)',
  'function deals(uint256) view returns (address,address,address,uint256,uint64,uint64,bytes32,uint8)',
  'function markDelivered(uint256)', 'function release(uint256)', 'function refundExpired(uint256)',
  'function claimAfterReview(uint256)', 'function cancelBySeller(uint256)', 'function dispute(uint256)', 'function resolve(uint256,uint256)'
]);
const tokenAbi = parseAbi(['function balanceOf(address) view returns (uint256)', 'function approve(address,uint256) returns (bool)']);
const E = { address: d.escrow, abi: escrowAbi }, T = { address: d.token, abi: tokenAbi };
assert.equal(await publicClient.getChainId(), 31337);
assert.notEqual(await publicClient.getBytecode({address:d.escrow}), undefined);
assert.notEqual(await publicClient.getBytecode({address:d.token}), undefined);
const balance = (account) => publicClient.readContract({ ...T, functionName: 'balanceOf', args: [account] });
const deal = (id) => publicClient.readContract({ ...E, functionName: 'deals', args: [id] });
async function tx(account, contract, functionName, args) {
  const hash = await wallet(account).writeContract({ ...contract, functionName, args });
  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  assert.equal(receipt.status, 'success');
  console.log(`${functionName} ${hash} block=${receipt.blockNumber}`);
}
async function create() {
  const id = await publicClient.readContract({ ...E, functionName: 'nextId' });
  const timestamp = (await publicClient.getBlock()).timestamp;
  await tx(d.buyer, T, 'approve', [d.escrow, 100_000_000n]);
  await tx(d.buyer, E, 'create', [d.seller, d.arbiter, 100_000_000n, timestamp + 86400n, keccak256(toHex('Local test terms'))]);
  assert.equal((await deal(id))[7], 1); return id;
}
async function advance(seconds) {
  await publicClient.request({method:'evm_increaseTime', params:[seconds]});
  await publicClient.request({method:'evm_mine', params:[]});
}
const startingEscrowBalance = await balance(d.escrow);
async function rejected(account, functionName, args) {
  const hash = await wallet(account).writeContract({...E, functionName, args, gas: 500000n});
  const receipt = await publicClient.waitForTransactionReceipt({hash});
  assert.equal(receipt.status, 'reverted');
  console.log(`${functionName} rejected ${hash} block=${receipt.blockNumber}`);
}
let before = await balance(d.seller), id = await create();
await rejected(d.arbiter, 'markDelivered', [id]);
await tx(d.seller, E, 'markDelivered', [id]); await tx(d.buyer, E, 'release', [id]);
assert.equal(await balance(d.seller) - before, 100_000_000n); assert.equal((await deal(id))[7], 4);
console.log('PASS release and unauthorized delivery');
before = await balance(d.buyer); let sellerBefore = await balance(d.seller); id = await create();
await tx(d.seller, E, 'markDelivered', [id]); await tx(d.buyer, E, 'dispute', [id]);
await tx(d.arbiter, E, 'resolve', [id, 40_000_000n]);
assert.equal(await balance(d.buyer) - before, -60_000_000n); assert.equal(await balance(d.seller) - sellerBefore, 60_000_000n); assert.equal((await deal(id))[7], 6);
console.log('PASS dispute split 40/60');
before = await balance(d.buyer); id = await create(); await advance(86400);
await tx(d.arbiter, E, 'refundExpired', [id]); assert.equal(await balance(d.buyer), before); assert.equal((await deal(id))[7], 5);
console.log('PASS expired refund by third party');
before = await balance(d.seller); id = await create(); await tx(d.seller, E, 'markDelivered', [id]); await advance(172800);
await tx(d.arbiter, E, 'claimAfterReview', [id]); assert.equal(await balance(d.seller) - before, 100_000_000n); assert.equal((await deal(id))[7], 4);
console.log('PASS review timeout release');
before = await balance(d.buyer); id = await create(); await tx(d.seller, E, 'cancelBySeller', [id]);
assert.equal(await balance(d.buyer), before); assert.equal((await deal(id))[7], 5);
await rejected(d.seller, 'cancelBySeller', [id]);
assert.equal(await balance(d.escrow), startingEscrowBalance);
console.log(`PASS seller cancellation and replay guard; escrow balance restored to ${startingEscrowBalance}`);
