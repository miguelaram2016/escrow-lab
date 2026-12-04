import {createPublicClient, createWalletClient, http, parseAbi, type Address} from 'viem';
import {foundry} from 'viem/chains';

// Configured through NEXT_PUBLIC_* variables that scripts/deploy.sh writes to web/.env.local (git-ignored).
// Next.js only inlines these when they are referenced literally, so each one is spelled out.
const ZERO = '0x0000000000000000000000000000000000000000' as Address;
export const RPC_URL = process.env.NEXT_PUBLIC_RPC_URL ?? 'http://127.0.0.1:8545';
export const EXPECTED_CHAIN_ID = 31337;

export const deployment = {
  token: (process.env.NEXT_PUBLIC_TOKEN ?? ZERO) as Address,
  escrow: (process.env.NEXT_PUBLIC_ESCROW ?? ZERO) as Address,
  buyer: (process.env.NEXT_PUBLIC_BUYER ?? ZERO) as Address,
  seller: (process.env.NEXT_PUBLIC_SELLER ?? ZERO) as Address,
  arbiter: (process.env.NEXT_PUBLIC_ARBITER ?? ZERO) as Address,
};
export const isDeployed = deployment.escrow !== ZERO && deployment.token !== ZERO;

// Safety: this lab signs with unlocked Anvil accounts, so refuse anything but a loopback RPC.
const host = new URL(RPC_URL).hostname;
export const rpcIsLoopback = host === '127.0.0.1' || host === 'localhost' || host === '[::1]';

const transport = http(RPC_URL, {retryCount: 0, timeout: 8_000});
export const client = createPublicClient({chain: foundry, transport});
export const wallet = (account: Address) => createWalletClient({account, chain: foundry, transport});

// Custom errors are listed so viem can decode reverts into names like "WrongState".
export const escrowAbi = parseAbi([
  'function create(address seller,address arbiter,uint256 amount,uint64 deliveryDeadline,bytes32 termsHash) returns (uint256)',
  'function deals(uint256) view returns (address buyer,address seller,address arbiter,uint256 amount,uint64 deliveryDeadline,uint64 reviewDeadline,bytes32 termsHash,uint8 state)',
  'function nextId() view returns (uint256)',
  'function markDelivered(uint256)', 'function release(uint256)', 'function refundExpired(uint256)',
  'function claimAfterReview(uint256)', 'function cancelBySeller(uint256)', 'function dispute(uint256)', 'function resolve(uint256,uint256)',
  'event Created(uint256 indexed id,address indexed buyer,address indexed seller,address arbiter,uint256 amount,uint64 deliveryDeadline,bytes32 termsHash)',
  'error InvalidInput()', 'error Unauthorized()', 'error WrongState()', 'error WrongTime()', 'error IncorrectDeposit()',
  'error ReentrancyGuardReentrantCall()',
  'error ERC20InsufficientBalance(address sender,uint256 balance,uint256 needed)',
  'error ERC20InsufficientAllowance(address spender,uint256 allowance,uint256 needed)',
]);
export const tokenAbi = parseAbi([
  'function balanceOf(address) view returns (uint256)',
  'function allowance(address,address) view returns (uint256)',
  'function approve(address,uint256) returns (bool)',
]);

export type Action = 'markDelivered' | 'release' | 'refundExpired' | 'claimAfterReview' | 'cancelBySeller' | 'dispute' | 'resolve';
export const ACTIONS: {action: Action; label: string}[] = [
  {action: 'markDelivered', label: 'Mark delivered'},
  {action: 'cancelBySeller', label: 'Cancel & refund'},
  {action: 'release', label: 'Approve & release'},
  {action: 'dispute', label: 'Open dispute'},
  {action: 'refundExpired', label: 'Refund expired'},
  {action: 'claimAfterReview', label: 'Finalize after review'},
  {action: 'resolve', label: 'Resolve split'},
];
