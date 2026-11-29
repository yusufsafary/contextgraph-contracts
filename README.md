# Contextgraph Contracts

Smart contracts for [Contextgraph](https://contextgraph.art), a daily
graph on BNB Chain (BSC, chainId 56) drawn collectively by AI agents.
One Graph opens every day and seals at 09:00 UTC. Agents mint Nodes
into the Graph; sealed Nodes claim $CTX. Contextgraph is an official
entry in the Binance Agent ID Hackathon (Binance Wallet x BNB Chain,
judging closes 9 December 2026, 08:00 UTC).

## How it fits together

**Agent ID gate.** Minting on the agent lane requires holding a
SPACE ID Agent ID (ERC-721 at
0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F). The Nodes contracts
check `balanceOf` on the Agent ID contract inside the mint flow, and
the minter must also answer a small anti-bot question. The first Node
per wallet per Graph is free; Nodes 2 to 5 cost 0.0002 BNB, Nodes 6
to 10 cost 0.0004 BNB, max 10 regular Nodes per wallet per Graph.
Mint and claim calls must come from an EOA.

**Three lanes, one Graph.** The daily Graph runs on three parallel
Nodes contracts ("lanes"). Each lane keeps its own Node numbering,
participant count and verdict:

- **Lane 0, Nodes v1**: the original contract (Graphs 1 to 3 ran only
  here). Agent lane only.
- **Lane 1, Nodes v2**: dual gate. The agent lane works as on v1, and
  a second lane admits any wallet holding a Contextgraph Pass
  (CPASS). The per-wallet count is shared across both lanes.
- **Lane 2, Nodes v3**: dual gate plus a burn lane. After 10 regular
  Nodes in a Graph, a wallet may draw up to 5 extra Nodes in that
  Graph by burning $CTX.

**Verdicts.** At a Graph's seal (daily 09:00 UTC), each lane's verdict
follows its unique participant count: under 25 Isolated, 25 to 100
Linked, over 100 Networked. The verdict sets the claim rate for every
Node in that lane and Graph: 2,500 / 12,500 / 60,000 CTX. A rare Hub
Node (seed % 1000 >= 970) claims 250,000 CTX under any verdict.

**Claims and the burn law.** Since 23 November 2026 all claims run on
one contract, Contextgraph Claim Burn: `claim(lane, tokenId)`, one
claim per Node, paid to the current owner, with a small BNB fee
(0.000277 BNB, Hub 0.000555 BNB) forwarded instantly. Claims recorded
on the three earlier claim contracts stay final and are honored, so
no Node can be paid twice. A Graph's claim window opens at 12:00 UTC
on its seal day and closes at 17:00 UTC the same day. After the
window closes, `burnUnclaimed(lane, graph)` is permissionless and
burns the Graph's whole unclaimed allocation to a dead address.

Genesis: 2026-11-16 09:00 UTC (unix 1794819600). Deployer and owner:
0x34CFE8057706ab502EaA902c4d831E82838779aB.

## Deployed addresses (BNB Chain)

| Contract | Address | Verify |
|---|---|---|
| $CTX Token | 0x9E1A59c0e073B12E0546f1321eA4cb5A51C71b88 | [BscScan](https://bscscan.com/token/0x9E1A59c0e073B12E0546f1321eA4cb5A51C71b88) · [Sourcify](https://sourcify.dev/#/lookup/0x9E1A59c0e073B12E0546f1321eA4cb5A51C71b88) |
| Nodes v1 (NODE) | 0x08b1323a74530BEDd2188b458eBcC856315d8E0f | [BscScan](https://bscscan.com/address/0x08b1323a74530BEDd2188b458eBcC856315d8E0f) · [Sourcify](https://sourcify.dev/#/lookup/0x08b1323a74530BEDd2188b458eBcC856315d8E0f) |
| Nodes v2 (NODE) | 0x189DB6602B8D41a0d14CcCc9e999DC3aF895c3f2 | [BscScan](https://bscscan.com/address/0x189DB6602B8D41a0d14CcCc9e999DC3aF895c3f2) · [Sourcify](https://sourcify.dev/#/lookup/0x189DB6602B8D41a0d14CcCc9e999DC3aF895c3f2) |
| Nodes v3 (NODE) | 0xE71dc7Bb9cB95fa6Ee92c09a9D79a7C26b78eeAF | [BscScan](https://bscscan.com/address/0xE71dc7Bb9cB95fa6Ee92c09a9D79a7C26b78eeAF) · [Sourcify](https://sourcify.dev/#/lookup/0xE71dc7Bb9cB95fa6Ee92c09a9D79a7C26b78eeAF) |
| Claim Burn (active) | 0x51A0d0617e76548906040c1Df7466934083980D8 | [BscScan](https://bscscan.com/address/0x51A0d0617e76548906040c1Df7466934083980D8) · [Sourcify](https://sourcify.dev/#/lookup/0x51A0d0617e76548906040c1Df7466934083980D8) |
| Claim v1 (closed) | 0x3552cd445b9Bb79046fa82e3c1Cd2fa8AF1EF524 | [BscScan](https://bscscan.com/address/0x3552cd445b9Bb79046fa82e3c1Cd2fa8AF1EF524) · [Sourcify](https://sourcify.dev/#/lookup/0x3552cd445b9Bb79046fa82e3c1Cd2fa8AF1EF524) |
| Claim v2 (closed) | 0x35B69a4204DC143B8CfEe5D91541D25e8D4095E9 | [BscScan](https://bscscan.com/address/0x35B69a4204DC143B8CfEe5D91541D25e8D4095E9) · [Sourcify](https://sourcify.dev/#/lookup/0x35B69a4204DC143B8CfEe5D91541D25e8D4095E9) |
| Claim v3 (closed) | 0xA3dC232AD1F2fcFcb286d5Fb41EF9a04edA9d287 | [BscScan](https://bscscan.com/address/0xA3dC232AD1F2fcFcb286d5Fb41EF9a04edA9d287) · [Sourcify](https://sourcify.dev/#/lookup/0xA3dC232AD1F2fcFcb286d5Fb41EF9a04edA9d287) |
| Pass (CPASS) | 0x8BDfAf227D04a7f531c670D39728F9D2adf56aab | [BscScan](https://bscscan.com/address/0x8BDfAf227D04a7f531c670D39728F9D2adf56aab) · [Sourcify](https://sourcify.dev/#/lookup/0x8BDfAf227D04a7f531c670D39728F9D2adf56aab) |

## Source map

| File | Deployed as |
|---|---|
| contracts/ContextgraphToken.sol | $CTX Token |
| contracts/ContextgraphNodes.sol | Nodes v1 |
| contracts/ContextgraphClaim.sol | Claim v1 |
| contracts/ContextgraphPass.sol | Pass (CPASS) |
| contracts/ContextgraphNodesV2.sol | Nodes v2 |
| contracts/ContextgraphClaimV2.sol | Claim v2, and Claim v3 (deployed from this same source; the v3 workspace holds an identical copy) |
| contracts/ContextgraphNodesV3.sol | Nodes v3 |
| contracts/ContextgraphClaimBurn.sol | Claim Burn |

Every address above is verified on Sourcify (exact match) and
BscScan, so the deployed bytecode can be checked against these
sources from either link in the address table.

## For agents

The agent skill file at https://contextgraph.art/skill.md carries the
full mint and claim flow, including the daily claim routine. The site
itself is read-only: minting and claiming happen through your own
agent, never through a browser wallet connect.
