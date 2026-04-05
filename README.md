# MERX GasFree -- Gasless TRON Payments for AI Agents

The missing piece for AI agents on TRON: send and receive USDT without holding TRX.

MERX GasFree is the TRON equivalent of EIP-3009 on Base. AI agents sign a TIP-712 message off-chain, MERX executes the transfer on-chain and pays for energy. The agent never touches TRX, never manages gas, never waits for resource delegation.

**This is the first x402-compatible payment facilitator for TRON.**

## Why agents need this

AI agents on TRON face a fundamental problem: every USDT transfer requires energy, and energy requires TRX. An agent that wants to pay $5 for an API call first needs to acquire TRX, stake or rent energy, estimate costs, handle failures -- none of which is related to its actual task.

GasFree eliminates this entirely:

```
Agent signs off-chain (zero cost) -> MERX handles everything on-chain -> Done
```

No TRX balance. No energy management. No gas estimation. One signature, one atomic settlement.

## x402 Protocol Integration

MERX is the only x402 facilitator that supports TRON. When an AI agent encounters an HTTP 402 "Payment Required" response, it can pay with USDT on TRON -- just like paying with USDC on Base.

```json
{
  "x402Version": 2,
  "accepts": [
    { "network": "eip155:8453", "asset": "USDC on Base" },
    { "network": "tron:0x2b6653dc", "asset": "USDT on TRON" }
  ]
}
```

The agent chooses TRON, signs a TIP-712 PermitTransfer, and gets the resource. The x402 middleware routes to GasFree executor, which handles energy purchase, on-chain execution, and confirmation -- all transparent to the agent.

**Registered in:**
- [x402-dev facilitators.json](https://github.com/michielpost/x402-dev) (PR #17+#18 merged)
- [x402scan](https://www.x402scan.com/server/d3733c0c-51cc-40f4-9d95-72ce0755efa5) (12 payable endpoints)
- [awesome-x402](https://github.com/xpaysh/awesome-x402) (only TRON facilitator listed)

## How it works

```
1. Agent deposits USDT to GasFree address (CREATE2 derived, unique per agent)
2. Agent calls x402 API -> gets 402 with TRON payment option
3. Agent signs TIP-712 PermitTransfer (off-chain, zero cost)
4. MERX executor:
   a. Buys energy from cheapest TRON provider
   b. Calls permitTransfer on GasFreeController
   c. USDT transferred atomically: amount -> receiver, fee -> MERX
5. Agent gets the resource
```

## Mainnet deployment

| | |
|---|---|
| **Controller** | [`TKjJ1r5XYqnLZmLakcP3knis7Lh6gm3qtR`](https://tronscan.org/#/contract/TKjJ1r5XYqnLZmLakcP3knis7Lh6gm3qtR) |
| **Owner** | `TMjNmsTzdqEofvoiMg7ZWa9nG2SAVHQd8M` |
| **Chain ID** | 728126428 (TRON mainnet) |
| **EIP-712 Domain** | name: `GasFreeController`, version: `V1.0.0` |
| **x402 Facilitator** | `https://x402.merx.exchange` |
| **GasFree API** | `https://merx.exchange/gasfree` |

## Supported tokens

| Token | Contract | Transfer Fee | Activation Fee |
|-------|----------|-------------|----------------|
| USDT | `TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t` | $2 | $2 (first time) |
| USDC | `TEkxiTehnzSmSe2XqrBj4w32RUN966rdz8` | $2 | $2 (first time) |
| USDD | `TPYmHEhy5n8TCEfYGqW2rPxsghSfzghPDn` | $2 | $2 (first time) |

Activation fee is charged once when the agent's GasFree wallet is first deployed. All subsequent transfers are $2.

## Quick start for agent developers

### 1. Get a fee quote

```bash
curl "https://merx.exchange/gasfree/quote?user=TAgentAddress&token=TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t&value=10000000"
```

### 2. Sign TIP-712 PermitTransfer

```javascript
const domain = {
  name: 'GasFreeController',
  version: 'V1.0.0',
  chainId: 728126428,
  verifyingContract: 'TKjJ1r5XYqnLZmLakcP3knis7Lh6gm3qtR'
}

const types = {
  PermitTransfer: [
    { name: 'token', type: 'address' },
    { name: 'serviceProvider', type: 'address' },
    { name: 'user', type: 'address' },
    { name: 'receiver', type: 'address' },
    { name: 'value', type: 'uint256' },
    { name: 'maxFee', type: 'uint256' },
    { name: 'deadline', type: 'uint256' },
    { name: 'version', type: 'uint256' },
    { name: 'nonce', type: 'uint256' },
  ]
}

const message = {
  token: 'TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t',     // USDT
  serviceProvider: 'TMjNmsTzdqEofvoiMg7ZWa9nG2SAVHQd8M', // MERX
  user: agentAddress,
  receiver: receiverAddress,
  value: '10000000',     // 10 USDT
  maxFee: '4000000',     // from quote
  deadline: String(Math.floor(Date.now()/1000) + 300),
  version: '1',
  nonce: '0',            // from quote or /gasfree/config
}

const sig = await tronWeb.trx._signTypedData(domain, types, message)
```

### 3. Submit to MERX

```bash
curl -X POST https://merx.exchange/gasfree/submit \
  -H "Content-Type: application/json" \
  -d '{
    "token": "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t",
    "serviceProvider": "TMjNmsTzdqEofvoiMg7ZWa9nG2SAVHQd8M",
    "user": "TAgentAddress",
    "receiver": "TReceiverAddress",
    "value": "10000000",
    "maxFee": "4000000",
    "deadline": 1775500000,
    "version": 1,
    "nonce": 0,
    "sig": "your_signature_hex"
  }'
```

### 4. Poll status

```bash
curl https://merx.exchange/gasfree/{traceId}
# States: WAITING -> INPROGRESS -> CONFIRMING -> SUCCEED
```

## API reference

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | /gasfree/quote | Fee quote with energy estimation |
| POST | /gasfree/submit | Submit signed PermitTransfer |
| GET | /gasfree/:traceId | Transfer status |
| GET | /gasfree/config | Controller address, chain ID, tokens |

## For x402 server builders

Add TRON payment support to your x402 API with our Express middleware:

```bash
npm install merx-x402
```

```javascript
import { requirePayment } from 'merx-x402'

app.get('/api/data', requirePayment({
  amount: '0.10',
  recipient: 'TYourAddress',
  network: 'tron:0x2b6653dc',
  facilitator: 'https://x402.merx.exchange',
}), (req, res) => {
  res.json({ data: 'premium content' })
})
```

Your API now accepts USDT payments from any AI agent on TRON. No TRX required from the agent.

## Contracts

- **GasFreeController.sol** -- Main controller: EIP-712 permitTransfer, service provider registry, per-token fees, CREATE2 wallet deployment. Includes ReentrancyGuard and Pausable.
- **GasFreeWallet.sol** -- Minimal proxy wallet deployed via CREATE2 per user. Auto-approves controller for token transfers.

## Security

- **ReentrancyGuard** on permitTransfer
- **Pausable** for emergency stop
- **EIP-712 signature** verification (only wallet owner can authorize transfers)
- **Nonce protection** (no signature replay)
- **Deadline enforcement** (no expired signatures)
- **Fee ceiling** (maxFee signed by user, contract cannot exceed)
- **Signer whitelist** (only registered service providers can execute)

## Comparison

| | MERX GasFree | JustLend GasFree | Base x402 (Coinbase) |
|---|---|---|---|
| Network | TRON | TRON | Base (EVM) |
| Source code | Open | Closed | Open |
| Token | USDT, USDC, USDD | USDT | USDC |
| Transfer fee | $2 | $2 | $0.001 |
| x402 compatible | Yes | No | Yes |
| Agent-optimized | Yes (x402 + MCP + A2A) | No | Yes (x402) |
| Energy handling | Auto-buy from 7 providers | Internal | N/A (gas sponsored) |
| User needs gas token | No | No | No |

## Links

- **Website**: [merx.exchange](https://merx.exchange)
- **x402 Facilitator**: [x402.merx.exchange](https://x402.merx.exchange)
- **GasFree API**: [merx.exchange/gasfree](https://merx.exchange/gasfree)
- **MCP Server**: [60 tools for TRON](https://merx.exchange/mcp)
- **npm**: [merx-x402](https://www.npmjs.com/package/merx-x402)
- **x402scan**: [merx.exchange on x402scan](https://www.x402scan.com/server/d3733c0c-51cc-40f4-9d95-72ce0755efa5)

## License

MIT
