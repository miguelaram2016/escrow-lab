'use client';
import {useCallback, useEffect, useRef, useState} from 'react';
import {
  BaseError, ContractFunctionRevertedError, HttpRequestError, TimeoutError, TransactionReceiptNotFoundError, UserRejectedRequestError,
  formatUnits, keccak256, parseEventLogs, parseUnits, toHex,
  type Address, type Hash, type TransactionReceipt,
} from 'viem';
import {ACTIONS, EXPECTED_CHAIN_ID, RPC_URL, client, deployment, escrowAbi, isDeployed, rpcIsLoopback, tokenAbi, wallet, type Action} from '../lib/chain';

const STATE_NAMES = ['Unknown', 'Funded', 'Delivered', 'Disputed', 'Released', 'Refunded', 'Resolved'];
const STORAGE_KEY = 'escrow-lab:pending-txs';
const POLL_MS = 2000;

type Role = 'buyer' | 'seller' | 'arbiter';
type Deal = {buyer: Address; seller: Address; arbiter: Address; amount: bigint; deliveryDeadline: bigint; reviewDeadline: bigint; termsHash: Hash; state: number};
type Conn = 'checking' | 'ok' | 'rpc-down' | 'wrong-network' | 'not-deployed' | 'unsafe-rpc';
type Snapshot = {id: string; role: Role; deal: Deal; balance: bigint; blockNumber: bigint; blockTime: bigint; available: Partial<Record<Action, string | null>>};
type TxStatus = 'pending' | 'confirmed' | 'reverted' | 'unknown';
type Tx = {hash: Hash; label: string; status: TxStatus; block?: string};

const REASONS: Record<string, string> = {
  Unauthorized: 'Unauthorized: not your role',
  WrongState: 'Wrong state for this action',
  WrongTime: 'Wrong time window',
  InvalidInput: 'Invalid input',
  IncorrectDeposit: 'Token delivered the wrong deposit amount',
  ReentrancyGuardReentrantCall: 'Re-entrant call blocked',
};

class ConnError extends Error {
  constructor(public kind: Conn, message: string) { super(message); }
}

const utc = (n: bigint) => new Date(Number(n) * 1000).toISOString().replace('T', ' ').slice(0, 19) + ' UTC';

function units(s: string): bigint {
  if (!/^\d+(\.\d{1,6})?$/.test(s.trim())) throw Error('Enter a nonnegative amount with at most six decimals.');
  return parseUnits(s.trim(), 6);
}
function parseId(s: string): bigint {
  if (!/^\d+$/.test(s.trim()) || BigInt(s.trim()) <= 0n) throw Error('Enter a positive whole-number deal ID.');
  return BigInt(s.trim());
}
function isRpcDown(e: unknown) {
  return e instanceof BaseError && !!e.walk(x => x instanceof HttpRequestError || x instanceof TimeoutError);
}
function explain(e: unknown): string {
  if (e instanceof ConnError) return e.message;
  if (e instanceof BaseError) {
    if (e.walk(x => x instanceof UserRejectedRequestError)) return 'Transaction rejected. Nothing was sent.';
    if (isRpcDown(e)) return `RPC unreachable at ${RPC_URL}.`;
    const r = e.walk(x => x instanceof ContractFunctionRevertedError);
    if (r instanceof ContractFunctionRevertedError) {
      const name = r.data?.errorName ?? r.reason ?? r.shortMessage;
      return REASONS[name] ?? name;
    }
    return e.shortMessage;
  }
  return e instanceof Error ? e.message : String(e);
}

async function ensureNetwork() {
  if (!rpcIsLoopback) throw new ConnError('unsafe-rpc', `Refusing non-loopback RPC ${RPC_URL}. This lab signs with public test keys.`);
  if (!isDeployed) throw new ConnError('not-deployed', 'No deployment configured. Run scripts/deploy.sh, then restart the dev server.');
  let id: number;
  try { id = await client.getChainId(); } catch (e) {
    if (isRpcDown(e)) throw new ConnError('rpc-down', `Cannot reach the local RPC at ${RPC_URL}. Is Anvil running?`);
    throw e;
  }
  if (id !== EXPECTED_CHAIN_ID) throw new ConnError('wrong-network', `Wrong network: chain ${id}. Expected local Anvil ${EXPECTED_CHAIN_ID}.`);
}

/** Why an action would fail right now (null = it would succeed), judged by the node against the next block. */
async function whyNot(who: Role, action: Action, id: bigint, split = 0n): Promise<string | null> {
  try {
    await client.simulateContract({
      account: deployment[who], address: deployment.escrow, abi: escrowAbi, functionName: action,
      args: action === 'resolve' ? [id, split] : [id], blockTag: 'pending',
    } as never);
    return null;
  } catch (e) {
    if (isRpcDown(e)) throw e;
    return explain(e);
  }
}

async function readSnapshot(idText: string, role: Role): Promise<Snapshot> {
  await ensureNetwork();
  const id = parseId(idText);
  const [d, balance, block] = await Promise.all([
    client.readContract({address: deployment.escrow, abi: escrowAbi, functionName: 'deals', args: [id]}),
    client.readContract({address: deployment.token, abi: tokenAbi, functionName: 'balanceOf', args: [deployment[role]]}),
    client.getBlock(),
  ]);
  const deal: Deal = {buyer: d[0], seller: d[1], arbiter: d[2], amount: d[3], deliveryDeadline: d[4], reviewDeadline: d[5], termsHash: d[6], state: d[7]};
  const available: Snapshot['available'] = {};
  if (deal.state !== 0) {
    const results = await Promise.all(ACTIONS.map(a => whyNot(role, a.action, id)));
    ACTIONS.forEach((a, i) => { available[a.action] = results[i]; });
  }
  return {id: idText.trim(), role, deal, balance, blockNumber: block.number, blockTime: block.timestamp, available};
}

/** Poll for the receipt ourselves: viem's helper waits for a *new block*, which a quiet Anvil never mines. */
async function waitForReceipt(hash: Hash): Promise<TransactionReceipt> {
  const giveUp = Date.now() + 90_000;
  for (;;) {
    try { return await client.getTransactionReceipt({hash}); }
    catch (e) {
      const transient = e instanceof TransactionReceiptNotFoundError || isRpcDown(e); // keep trying through an RPC blip
      if (!transient) throw e;
    }
    if (Date.now() > giveUp) throw Error('Timed out waiting for the receipt.');
    await new Promise(r => setTimeout(r, 500));
  }
}

function loadPending(): Tx[] {
  try { return JSON.parse(localStorage.getItem(STORAGE_KEY) ?? '[]'); } catch { return []; }
}
function savePending(txs: Tx[]) {
  localStorage.setItem(STORAGE_KEY, JSON.stringify(txs.filter(t => t.status === 'pending')));
}

export default function Page() {
  const [role, setRole] = useState<Role>('buyer');
  const [amount, setAmount] = useState('100');
  const [terms, setTerms] = useState('Deliver a working software prototype');
  const [days, setDays] = useState('7');
  const [id, setId] = useState('1');
  const [split, setSplit] = useState('50');
  const [theme, setTheme] = useState('dark');
  const [snap, setSnap] = useState<Snapshot | null>(null);
  const [conn, setConn] = useState<Conn>('checking');
  const [connMsg, setConnMsg] = useState('');
  const [problem, setProblem] = useState('');
  const [txs, setTxs] = useState<Tx[]>([]);
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);   // synchronous lock: blocks a second click before React re-renders
  const seq = useRef(0);           // only the newest refresh may write state (out-of-order replies are dropped)
  const txsRef = useRef<Tx[]>([]);

  const account = deployment[role];
  const view = snap && snap.role === role && snap.id === id.trim() ? snap : null; // never show another role's/ID's data

  const refresh = useCallback(async () => {
    const mine = ++seq.current;
    try {
      const s = await readSnapshot(id, role);
      if (mine !== seq.current) return;
      setSnap(s); setConn('ok'); setConnMsg(''); setProblem('');
    } catch (e) {
      if (mine !== seq.current) return;
      if (e instanceof ConnError) { setConn(e.kind); setConnMsg(e.message); setProblem(''); }
      else if (isRpcDown(e)) { setConn('rpc-down'); setConnMsg(`Cannot reach the local RPC at ${RPC_URL}. Is Anvil running?`); }
      else { setConn('ok'); setConnMsg(''); setProblem(explain(e)); setSnap(null); }
    }
  }, [id, role]);

  useEffect(() => {
    refresh();
    const t = setInterval(refresh, POLL_MS);
    return () => clearInterval(t);
  }, [refresh]);

  function setTx(hash: Hash, patch: Partial<Tx> & {label?: string}) {
    const cur = txsRef.current;
    const found = cur.find(t => t.hash === hash);
    const fresh: Tx = {hash, label: patch.label ?? 'transaction', status: 'pending', ...patch};
    txsRef.current = found ? cur.map(t => (t.hash === hash ? {...t, ...patch} : t)) : [fresh, ...cur].slice(0, 8);
    setTxs(txsRef.current); savePending(txsRef.current);
  }

  /** Wait for a mined receipt; the hash is persisted first so a reload can resume watching it. */
  async function track(hash: Hash, label: string): Promise<TransactionReceipt | null> {
    setTx(hash, {label, status: 'pending'});
    try {
      const r = await waitForReceipt(hash);
      setTx(hash, {status: r.status === 'success' ? 'confirmed' : 'reverted', block: String(r.blockNumber)});
      refresh();
      return r;
    } catch (e) {
      setTx(hash, {status: 'unknown'});
      setMessage(`Could not confirm ${label}: ${explain(e)} Check the transaction hash on the node before retrying.`);
      return null;
    }
  }

  useEffect(() => { // resume anything that was pending when the page was closed or reloaded
    for (const t of loadPending()) track(t.hash, t.label);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function submit(fn: (who: Role) => Promise<void>) {
    if (busyRef.current) return;
    busyRef.current = true; setBusy(true); setMessage('');
    try { await ensureNetwork(); await fn(role); }
    catch (e) {
      if (e instanceof ConnError) { setConn(e.kind); setConnMsg(e.message); }
      setMessage(explain(e));
    } finally { busyRef.current = false; setBusy(false); refresh(); }
  }

  async function create(who: Role) {
    if (who !== 'buyer') throw Error('Only the buyer can fund a new agreement.');
    const value = units(amount), d = Number(days);
    if (!terms.trim() || value <= 0n || !Number.isInteger(d) || d < 1 || d > 365) throw Error('Enter terms, a positive amount and 1–365 days.');
    const w = wallet(deployment.buyer);
    const allowance = await client.readContract({address: deployment.token, abi: tokenAbi, functionName: 'allowance', args: [deployment.buyer, deployment.escrow]});
    if (allowance < value) { // skip the approval on retry if an earlier attempt already granted enough
      setMessage('Step 1/2: approving mUSDC…');
      const a = await track(await w.writeContract({address: deployment.token, abi: tokenAbi, functionName: 'approve', args: [deployment.escrow, value]}), 'approve');
      if (a?.status !== 'success') throw Error('Approval did not confirm, so nothing was funded.');
    }
    setMessage('Step 2/2: funding escrow…');
    const block = await client.getBlock();
    const termsHash = keccak256(toHex(terms));
    const args = [deployment.seller, deployment.arbiter, value, block.timestamp + BigInt(d) * 86400n, termsHash] as const;
    try {
      await client.simulateContract({account: deployment.buyer, address: deployment.escrow, abi: escrowAbi, functionName: 'create', args});
    } catch (e) { throw Error(`Approved, but funding was not sent: ${explain(e)}. The allowance remains and will be reused on retry.`); }
    const r = await track(await w.writeContract({address: deployment.escrow, abi: escrowAbi, functionName: 'create', args}), 'fund escrow');
    if (!r) return;
    if (r.status !== 'success') throw Error('Funding transaction reverted on-chain. No agreement was created.');
    const ev = parseEventLogs({abi: escrowAbi, eventName: 'Created', logs: r.logs}).find(l => l.address.toLowerCase() === deployment.escrow.toLowerCase());
    if (!ev) throw Error('Funded, but the Created event was not found; check the receipt.');
    setId(String(ev.args.id));
    setMessage(`Agreement #${ev.args.id} funded and confirmed in block ${r.blockNumber}.`);
  }

  async function act(who: Role, action: Action) {
    const n = parseId(id);
    const args = action === 'resolve' ? ([n, units(split)] as const) : ([n] as const);
    if (action === 'resolve' && view && args[1]! > view.deal.amount) throw Error('Refund cannot exceed the deposit.');
    try { // never send a transaction the node already says will fail
      await client.simulateContract({account: deployment[who], address: deployment.escrow, abi: escrowAbi, functionName: action, args, blockTag: 'pending'} as never);
    } catch (e) { throw Error(`Not sent: ${explain(e)}.`); }
    const label = ACTIONS.find(a => a.action === action)!.label;
    const hash = await wallet(deployment[who]).writeContract({address: deployment.escrow, abi: escrowAbi, functionName: action, args} as never);
    const r = await track(hash, label);
    if (!r) return;
    setMessage(r.status === 'success' ? `${label}: confirmed in block ${r.blockNumber}.` : `${label}: reverted on-chain in block ${r.blockNumber}. State changed before it was mined; nothing moved.`);
  }

  const deal = view?.deal;
  const state = deal?.state ?? 0;
  const resolveInput = state === 3;
  const locked = busy || conn !== 'ok';

  return (
    <main data-theme={theme}>
      <header>
        <div><small>AZTECH / EXPERIMENT 01</small><h1>Escrow Lab<span>.</span></h1><p>Programmable payments, without real money.</p></div>
        <button onClick={() => setTheme(theme === 'dark' ? 'light' : 'dark')}>{theme === 'dark' ? 'Light' : 'Dark'} mode</button>
      </header>
      <div className="notice">LOCAL TEST ONLY · Anvil {EXPECTED_CHAIN_ID} · mUSDC has no monetary value. Do not expose RPC publicly.</div>
      {conn !== 'ok' && conn !== 'checking' && <div className="notice bad" role="alert" data-testid="conn">{connMsg}{snap && conn === 'rpc-down' ? ' Showing last known state — it may be stale.' : ''}</div>}
      {conn === 'ok' && <small data-testid="conn-ok" className="address">Connected · chain {EXPECTED_CHAIN_ID}{view ? ` · block ${view.blockNumber}` : ''}</small>}

      <section className="roles">
        <div><label>Act as</label>
          <div className="switch">{(['buyer', 'seller', 'arbiter'] as Role[]).map(r => <button key={r} disabled={busy} className={role === r ? 'selected' : ''} onClick={() => setRole(r)}>{r}</button>)}</div>
        </div>
        <div><label>Mock balance</label><strong data-testid="balance">{view ? formatUnits(view.balance, 6) : '—'} mUSDC</strong><small className="address">{account}</small></div>
      </section>

      <div className="columns">
        <section className="panel"><small>01 / FUND</small><h2>New agreement</h2>
          <label htmlFor="terms">Agreement terms (hashed, not stored)</label><textarea id="terms" value={terms} onChange={e => setTerms(e.target.value)} />
          <label htmlFor="amount">Deposit (mUSDC)</label><input id="amount" value={amount} onChange={e => setAmount(e.target.value)} />
          <label htmlFor="days">Delivery window (days)</label><input id="days" value={days} onChange={e => setDays(e.target.value)} />
          <p>Seller and arbiter are separate disposable Anvil accounts. Review period: 2 days after delivery.</p>
          <button className="primary" disabled={locked || role !== 'buyer'} title={role !== 'buyer' ? 'Switch to the buyer to fund' : ''} onClick={() => submit(create)}>Approve &amp; fund escrow</button>
        </section>

        <section className="panel"><small>02 / MANAGE</small><h2>Agreement #{id}</h2>
          <div className="inline">
            <input aria-label="Deal ID" value={id} disabled={busy} onChange={e => setId(e.target.value)} />
            <button disabled={busy} onClick={() => refresh()}>Refresh</button>
          </div>
          {problem && <p role="alert" className="bad-text" data-testid="problem">{problem}</p>}
          <div className="status" data-testid="deal-status">{view ? (state === 0 ? 'No agreement with this ID' : `${STATE_NAMES[state]} · ${formatUnits(deal!.amount, 6)} mUSDC`) : '…'}</div>
          {deal && state > 0 && <>
            <p>Delivery by: {utc(deal.deliveryDeadline)}<br />Review ends: {deal.reviewDeadline ? utc(deal.reviewDeadline) : 'Not started'}<br />
              <span data-testid="chain-time">Chain time: {utc(view!.blockTime)} (block {String(view!.blockNumber)})</span></p>
            <small className="address">Terms hash: {deal.termsHash}</small>
            <small className="address">Buyer {deal.buyer}<br />Seller {deal.seller}<br />Arbiter {deal.arbiter}</small>
          </>}
          {deal && state > 0 && <div className="actions">
            {resolveInput && <><label htmlFor="split">Refund to buyer (mUSDC)</label><input id="split" value={split} onChange={e => setSplit(e.target.value)} /></>}
            {ACTIONS.map(({action, label}) => {
              const why = view?.available[action];
              const ok = why === null;
              return <div className="act" key={action}>
                <button disabled={locked || !ok} data-action={action} onClick={() => submit(who => act(who, action))}>{label}</button>
                {!ok && <small className="why">{why}</small>}
              </div>;
            })}
          </div>}
        </section>
      </div>

      <section className="panel"><small>03 / LIFECYCLE</small>
        <div className="steps">{['Funded', 'Delivered', 'Released', 'Disputed', 'Resolved', 'Refunded'].map(s => <span className={STATE_NAMES[state] === s ? 'active' : ''} key={s}>{s}</span>)}</div>
        <p>Fund → deliver → release; or dispute before review expires → arbitrate. If delivery never happens, refund after the deadline.</p>
        <p role="status" className="message" data-testid="message">{message || 'Ready for a local transaction.'}</p>
        {txs.length > 0 && <ul className="txs" data-testid="txs">{txs.map(t => <li key={t.hash} data-status={t.status}><b>{t.label}</b> · <span data-testid="tx-status">{t.status}</span>{t.block ? ` · block ${t.block}` : ''}<br /><code>{t.hash}</code></li>)}</ul>}
      </section>
      <footer>Educational prototype · Not audited · No mainnet support</footer>
    </main>
  );
}
