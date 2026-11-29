"""
Standalone veKAT (vKAT) vote optimizer for Katana (chain 747474).

Calculates only unless --send is supplied; --send signs with DEPLOYER_PRIVATE_KEY.
Needs web3==7.16.0 and requests. From the repo root:

    set -a && source .env && set +a
    docker run --rm -it -v $PWD/script:/s -e KATANA_RPC_URL -e DEPLOYER_PRIVATE_KEY vm-test:native \
        python /s/vekat_vote.py --voter 0x420ACF637D662b80cca8bEfb327AA24039E7e0Fa [--send]
"""

import argparse
import json
import os
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

import requests
from web3 import HTTPProvider, Web3

KATANA_RPC = os.getenv("KATANA_RPC_URL") or "https://rpc.katana.network"
KATANA_CHAIN_ID = 747474

GAUGE_VOTER = "0x5e755A3C5dc81A79DE7a7cEF192FFA60964c9352"  # AddressGaugeVoter proxy
ESCROW = "0x4d6fC15Ca6258b168225D283262743C623c13Ead"  # VotingEscrow proxy
IVOTES_ADAPTER = "0xB67Ac05e2C1d8592692a90BF61712274b988f25A"  # delegation adapter

MERKL_API = "https://api.merkl.xyz/v4/campaigns"
IPFS_GATEWAYS = ["https://gateway.pinata.cloud/ipfs/", "https://ipfs.io/ipfs/"]
NAME_CACHE_PATH = os.path.expanduser("~/.cache/vekat_gauge_names.json")

# Minimum allocations: {gauge: fraction_of_total_power}. Fractions must be positive and sum to at most 1.
PINNED_VOTES = {
    "0x3123e1D7f9Ba1d4DE587335113C7db7e892561AC": 0.10,  # WOOFI/ETH 30bps: 10% always (Katana handoff)
}

EPOCHS_PER_YEAR = 26  # 2-week epochs, matches the app
WEIGHT_PRECISION = 1_000_000  # vote() weights are relative; we emit ppm
# gauges with bribes but ~zero competing votes get a dust vote (captures ~all of
# the bribe); fraction of total power
DUST_FRACTION = 0.0001

VOTER_ABI = [
    {"name": "getAllGauges", "type": "function", "stateMutability": "view", "inputs": [], "outputs": [{"type": "address[]"}]},
    {"name": "getGauge", "type": "function", "stateMutability": "view", "inputs": [{"type": "address"}], "outputs": [{"type": "tuple", "components": [{"name": "active", "type": "bool"}, {"name": "created", "type": "uint256"}, {"name": "metadataURI", "type": "string"}]}]},
    {"name": "gaugeVotes", "type": "function", "stateMutability": "view", "inputs": [{"type": "address"}], "outputs": [{"type": "uint256"}]},
    {"name": "votes", "type": "function", "stateMutability": "view", "inputs": [{"type": "address"}, {"type": "address"}], "outputs": [{"type": "uint256"}]},
    {"name": "usedVotingPower", "type": "function", "stateMutability": "view", "inputs": [{"type": "address"}], "outputs": [{"type": "uint256"}]},
    {"name": "gaugesVotedFor", "type": "function", "stateMutability": "view", "inputs": [{"type": "address"}], "outputs": [{"type": "address[]"}]},
    {"name": "epochId", "type": "function", "stateMutability": "view", "inputs": [], "outputs": [{"type": "uint256"}]},
    {"name": "votingActive", "type": "function", "stateMutability": "view", "inputs": [], "outputs": [{"type": "bool"}]},
    {"name": "epochVoteEnd", "type": "function", "stateMutability": "view", "inputs": [], "outputs": [{"type": "uint256"}]},
    {"name": "currentEpochStart", "type": "function", "stateMutability": "view", "inputs": [], "outputs": [{"type": "uint256"}]},
    {"name": "enableUpdateVotingPowerHook", "type": "function", "stateMutability": "view", "inputs": [], "outputs": [{"type": "bool"}]},
    {"name": "totalVotingPowerCast", "type": "function", "stateMutability": "view", "inputs": [], "outputs": [{"type": "uint256"}]},
    {"name": "vote", "type": "function", "stateMutability": "nonpayable", "inputs": [{"type": "tuple[]", "components": [{"name": "weight", "type": "uint256"}, {"name": "gauge", "type": "address"}]}], "outputs": []},
]

ADAPTER_ABI = [
    {"name": "getVotes", "type": "function", "stateMutability": "view", "inputs": [{"type": "address"}], "outputs": [{"type": "uint256"}]},
    {"name": "getPastVotes", "type": "function", "stateMutability": "view", "inputs": [{"type": "address"}, {"type": "uint256"}], "outputs": [{"type": "uint256"}]},
]

ESCROW_ABI = [
    {"name": "votingPowerForAccount", "type": "function", "stateMutability": "view", "inputs": [{"type": "address"}], "outputs": [{"type": "uint256"}]},
]


def get_gauge_names(gauges):
    """gauge address -> name, from ipfs metadata (cached on disk)."""
    try:
        with open(NAME_CACHE_PATH) as handle:
            cache = json.load(handle)
        if not isinstance(cache, dict):
            cache = {}
    except (OSError, ValueError):
        cache = {}

    def fetch(uri):
        if uri.startswith("0x"):  # metadataURI is stored hex-encoded
            try:
                uri = bytes.fromhex(uri[2:]).decode()
            except ValueError:
                return None
        if not uri.startswith("ipfs://"):
            return None
        cid = uri[7:]
        if cache.get(cid):
            return cache[cid]
        for gateway in IPFS_GATEWAYS:
            try:
                r = requests.get(gateway + cid, timeout=10, headers={"User-Agent": "Mozilla/5.0"})
                name = r.json().get("name")
                if name:
                    cache[cid] = name
                    return name
            except Exception:
                continue
        return None

    uris = {g: info[2] for g, info in gauges.items()}
    with ThreadPoolExecutor(max_workers=4) as pool:
        names = dict(zip(uris, pool.map(fetch, uris.values())))

    try:
        os.makedirs(os.path.dirname(NAME_CACHE_PATH), exist_ok=True)
        with open(NAME_CACHE_PATH, "w") as handle:
            json.dump(cache, handle)
    except OSError:
        pass
    return {g: " ".join(n.split()) if n else g[:10] for g, n in names.items()}


def get_bribes(epoch_id):
    """gauge address (checksummed) -> {'usd': live $, 'ended_usd': expired $, 'rewards': [...]}

    Bribe campaigns can end BEFORE the vote window closes (the vbUSDC fee
    campaigns typically stop ~1 day early) - only live campaigns still accrue
    to vote changes, so only those feed the optimizer.
    """
    campaigns, seen = [], set()
    for status in ("LIVE", "PAST"):
        r = requests.get(
            MERKL_API,
            params={"chainId": KATANA_CHAIN_ID, "type": "ARAGON_BRIBES", "status": status, "items": 100},
            timeout=30,
        )
        r.raise_for_status()
        campaigns += [c for c in r.json() if c["campaignId"] not in seen and not seen.add(c["campaignId"])]
    now = time.time()
    bribes = {}
    for c in campaigns:
        params = c.get("params", {})
        if params.get("voterContract", "").lower() != GAUGE_VOTER.lower():
            continue
        if str(params.get("epochId")) != str(epoch_id):
            continue
        token = c["rewardToken"]
        amount = int(c["amount"]) / 10 ** token["decimals"]
        price = token.get("price")
        if price is None:
            print(f"WARNING: no price for reward token {token['symbol']}, counting as $0")
            price = 0
        gauge = Web3.to_checksum_address(params["gaugeId"])
        entry = bribes.setdefault(gauge, {"usd": 0.0, "ended_usd": 0.0, "rewards": [], "ends": []})
        if c["endTimestamp"] > now:
            # campaigns accrue time-weighted over their window: a re-vote now only
            # competes for the not-yet-accrued remainder
            duration = max(1, c["endTimestamp"] - c["startTimestamp"])
            frac_left = min(1.0, (c["endTimestamp"] - now) / duration)
            entry["usd"] += amount * price * frac_left
            entry["ended_usd"] += amount * price * (1 - frac_left)
            entry["rewards"].append((token["symbol"], amount * frac_left, amount * price * frac_left))
            entry["ends"].append(c["endTimestamp"])
        else:
            entry["ended_usd"] += amount * price
    return bribes


def get_kat_price():
    try:
        r = requests.get(
            "https://api.merkl.xyz/v4/tokens", timeout=15,
            params={"chainId": KATANA_CHAIN_ID, "symbol": "KAT"},
        )
        for t in r.json():
            if t.get("price"):
                return t["price"]
    except Exception:
        pass
    return None


def optimize(bribed, total_power):
    """Water-filling: maximize sum(B*x/(O+x)) s.t. sum(x) = total_power.

    bribed: {gauge: {'usd': B, 'others': O}}. Returns {gauge: votes}.
    Marginal value of a vote on g is B*O/(O+x)^2; at the optimum all funded
    gauges sit at the same marginal lambda: x(lambda) = sqrt(B*O/lambda) - O.
    """
    dust = total_power * DUST_FRACTION
    alloc = {}
    contested = {}
    for g, d in bribed.items():
        if d["usd"] <= 0:
            continue
        if d["others"] <= dust:  # nobody competing: dust vote captures ~everything
            alloc[g] = dust
        else:
            contested[g] = d
    budget = total_power - sum(alloc.values())
    if budget <= 0 or not contested:
        return alloc

    def spend(lam):
        return sum(
            max(0.0, (d["usd"] * d["others"] / lam) ** 0.5 - d["others"])
            for d in contested.values()
        )

    hi = max(d["usd"] / d["others"] for d in contested.values())  # max marginal at x=0
    lo = hi * 1e-18
    for _ in range(200):
        mid = (lo * hi) ** 0.5
        if spend(mid) > budget:
            lo = mid
        else:
            hi = mid
    lam = (lo * hi) ** 0.5
    for g, d in contested.items():
        x = max(0.0, (d["usd"] * d["others"] / lam) ** 0.5 - d["others"])
        if x > 0:
            alloc[g] = x
    # normalize rounding drift onto the largest allocation
    drift = total_power - sum(alloc.values())
    if alloc and drift:
        alloc[max(alloc, key=alloc.get)] += drift
    return alloc


def expected_usd(alloc, bribed):
    return sum(
        bribed[g]["usd"] * x / (bribed[g]["others"] + x)
        for g, x in alloc.items()
        if x > 0 and g in bribed
    )


def send_vote(w3, voter, voter_address, vote_tuples):
    """Sign with DEPLOYER_PRIVATE_KEY from the environment; never print key material."""
    if w3.eth.chain_id != KATANA_CHAIN_ID:
        raise SystemExit("ERROR: RPC is not connected to Katana (chain 747474)")
    if not vote_tuples or not voter.functions.votingActive().call():
        raise SystemExit("ERROR: empty allocation or voting window closed; nothing sent")
    try:
        account = w3.eth.account.from_key(os.environ["DEPLOYER_PRIVATE_KEY"])
    except (KeyError, ValueError):
        raise SystemExit("ERROR: DEPLOYER_PRIVATE_KEY is missing or invalid; source .env first") from None
    if account.address != voter_address:
        raise SystemExit("ERROR: DEPLOYER_PRIVATE_KEY address does not match --voter; nothing sent")

    tx = voter.functions.vote(vote_tuples).build_transaction({
        "from": account.address,
        "nonce": w3.eth.get_transaction_count(account.address, "pending"),
        "chainId": KATANA_CHAIN_ID,
    })
    tx["gas"] = int(tx["gas"] * 1.2)
    signed = account.sign_transaction(tx)
    tx_hash = w3.eth.send_raw_transaction(signed.raw_transaction)
    print(f"sent: 0x{tx_hash.hex().removeprefix('0x')}")
    receipt = w3.eth.wait_for_transaction_receipt(tx_hash, timeout=180)
    if receipt.status == 1:
        print(f"confirmed in block {receipt.blockNumber} (gas used {receipt.gasUsed:,})")
    else:
        raise SystemExit(f"ERROR: transaction REVERTED in block {receipt.blockNumber}")


def main():
    parser = argparse.ArgumentParser(description="veKAT optimal vote calculator (read-only by default)")
    parser.add_argument("--voter", required=True, help="public wallet address whose votes to optimize")
    parser.add_argument("--rpc-url", default=KATANA_RPC, help="Katana RPC URL (or set KATANA_RPC_URL)")
    parser.add_argument("--send", action="store_true", help="sign and broadcast vote() with DEPLOYER_PRIVATE_KEY")
    parser.add_argument("--yes", action="store_true", help="skip the confirmation prompt")
    args = parser.parse_args()
    if not Web3.is_address(args.voter):
        parser.error("--voter must be a valid 0x-prefixed Ethereum address")
    if args.yes and not args.send:
        parser.error("--yes requires --send")
    if any(not 0 < frac <= 1 for frac in PINNED_VOTES.values()) or sum(PINNED_VOTES.values()) > 1:
        parser.error("PINNED_VOTES fractions must be positive and sum to at most 1")

    voter_address = Web3.to_checksum_address(args.voter)
    w3 = Web3(HTTPProvider(args.rpc_url, request_kwargs={"timeout": 30}))
    if w3.eth.chain_id != KATANA_CHAIN_ID:
        raise SystemExit("ERROR: RPC is not connected to Katana (chain 747474)")

    voter = w3.eth.contract(address=Web3.to_checksum_address(GAUGE_VOTER), abi=VOTER_ABI)
    adapter = w3.eth.contract(address=Web3.to_checksum_address(IVOTES_ADAPTER), abi=ADAPTER_ABI)
    escrow = w3.eth.contract(address=Web3.to_checksum_address(ESCROW), abi=ESCROW_ABI)

    epoch_id = voter.functions.epochId().call()
    voting_active = voter.functions.votingActive().call()
    vote_end = voter.functions.epochVoteEnd().call()
    epoch_start = voter.functions.currentEpochStart().call()
    total_cast = voter.functions.totalVotingPowerCast().call() / 1e18

    # mirror the contract: live votes if the update hook is on, else snapshot at epoch start
    if voter.functions.enableUpdateVotingPowerHook().call():
        power_wei = adapter.functions.getVotes(voter_address).call()
    else:
        power_wei = adapter.functions.getPastVotes(voter_address, epoch_start).call()
    power = power_wei / 1e18
    own_power = escrow.functions.votingPowerForAccount(voter_address).call() / 1e18
    used_power = voter.functions.usedVotingPower(voter_address).call() / 1e18

    print(f"veKAT vote optimizer - epoch {epoch_id}")
    print(f"voter:            {voter_address}")
    print(f"voting power:     {power:,.0f} vKAT ({own_power:,.2f} own, {max(0, power - own_power):,.0f} delegated)")
    print(f"already voted:    {used_power:,.0f} vKAT this epoch")
    print(f"total power cast: {total_cast:,.0f} vKAT (all voters)")
    end_str = datetime.fromtimestamp(vote_end, tz=timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    hours_left = (vote_end - time.time()) / 3600
    print(f"vote window:      {'OPEN' if voting_active else 'CLOSED'}, ends {end_str} ({hours_left:,.1f}h)")
    print()

    gauge_list = voter.functions.getAllGauges().call()
    gauges = {}
    for g in gauge_list:
        info = voter.functions.getGauge(g).call()
        if not info[0]:  # inactive gauges can't be voted on
            continue
        gauges[g] = info
    bribes = get_bribes(epoch_id)
    kat_price = get_kat_price()

    pinned = {}
    for g, frac in PINNED_VOTES.items():
        g = Web3.to_checksum_address(g)
        if g not in gauges:
            print(f"WARNING: pinned gauge {g} is inactive/unknown, skipping its {frac:.0%}")
            continue
        pinned[g] = power * frac

    bribed = {}
    stats = {}
    for g in gauges:
        if g not in bribes and g not in pinned:
            continue
        total_votes = voter.functions.gaugeVotes(g).call() / 1e18
        mine = voter.functions.votes(voter_address, g).call() / 1e18
        # vote() resets our existing votes first, so we compete against others only
        stats[g] = {"usd": bribes.get(g, {}).get("usd", 0.0), "others": max(0.0, total_votes - mine), "mine": mine}
        if g in bribes:
            bribed[g] = stats[g]
    names = get_gauge_names({g: gauges[g] for g in stats})

    missing = set(bribes) - set(stats)
    for g in missing:
        print(f"WARNING: bribed gauge {g} is inactive/unknown, skipping ${bribes[g]['usd']:,.0f}")

    ended_total = sum(b["ended_usd"] for b in bribes.values())
    if ended_total > 0:
        print(
            f"NOTE: ${ended_total:,.0f} of this epoch's incentives already accrued (time-weighted)\n"
            "      to votes that were standing - the table below only counts what a re-vote\n"
            "      can still capture from the remaining campaign time"
        )
        live_ends = sorted({e for b in bribes.values() for e in b["ends"]})
        if live_ends:
            nxt = datetime.fromtimestamp(live_ends[0], tz=timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
            print(f"      live campaigns end starting {nxt}")
        print()

    if not any(d["usd"] > 0 for d in bribed.values()):
        print("no live vote incentives found for this epoch")
        return
    if power <= 0:
        print("address has zero voting power this epoch (no locks or delegations)")
        return

    # pinned votes go in first; the optimizer sees them as already-cast and
    # splits only the remaining budget
    budget = power - sum(pinned.values())
    bribed_adj = {
        g: {"usd": d["usd"], "others": d["others"] + pinned.get(g, 0.0)}
        for g, d in bribed.items()
    }
    alloc = dict(pinned)
    for g, x in optimize(bribed_adj, budget).items():
        alloc[g] = alloc.get(g, 0.0) + x
    # if the optimizer had nothing worth funding, park the leftover on the
    # pinned gauge (weights are relative on-chain, so unallocated power would
    # otherwise get redistributed pro-rata and distort the split)
    leftover = power - sum(alloc.values())
    if leftover > 0 and alloc:
        alloc[next(iter(pinned), max(alloc, key=alloc.get))] += leftover
    for g, frac in sorted(PINNED_VOTES.items(), key=lambda kv: -kv[1]):
        g = Web3.to_checksum_address(g)
        if g in pinned:
            print(f"pinned: {frac:.1%} of power -> {names[g]} ({g})")
    if pinned:
        print()

    if not alloc:
        print("no allocation available; nothing to send")
        return

    ev_optimal = expected_usd(alloc, bribed)
    ev_current = expected_usd({g: d["mine"] for g, d in bribed.items()}, bribed)
    best_single = max(bribed, key=lambda g: bribed[g]["usd"] * power / (bribed[g]["others"] + power))
    ev_allin = bribed[best_single]["usd"] * power / (bribed[best_single]["others"] + power)

    header = f"{'gauge':<24} {'bribes':>10} {'other votes':>14} {'$/1M now':>9} {'optimal vote':>14} {'%':>6} {'captured':>10} {'$/1M after':>10}"
    print(header)
    print("-" * len(header))
    for g in sorted(stats, key=lambda g: -alloc.get(g, 0)):
        d = stats[g]
        x = alloc.get(g, 0.0)
        rate_now = d["usd"] / (d["others"] / 1e6) if d["others"] else float("inf")
        rate_after = d["usd"] / ((d["others"] + x) / 1e6) if (d["others"] + x) else 0
        captured = d["usd"] * x / (d["others"] + x) if (d["others"] + x) else 0
        if g in bribes:
            rewards = "+".join(s for s, _, _ in bribes[g]["rewards"])
            if bribes[g]["ended_usd"] > 0:
                rewards = f"{rewards}+" if rewards else ""
                rewards += f"${bribes[g]['ended_usd']:,.0f} ended"
        else:
            rewards = "pinned"
        print(
            f"{names[g][:24]:<24} {d['usd']:>9,.0f}$ {d['others']:>14,.0f} {rate_now:>9,.2f} "
            f"{x:>14,.0f} {x / power * 100:>5.1f}% {captured:>9,.2f}$ {rate_after:>10,.2f}  [{rewards}]"
        )
    print()

    print(f"expected capture (optimal):     ${ev_optimal:,.2f} / epoch")
    if used_power > 0:
        print(f"expected capture (current vote): ${ev_current:,.2f} / epoch  (+${ev_optimal - ev_current:,.2f} by re-voting)")
    print(f"expected capture (all-in best):  ${ev_allin:,.2f} / epoch  [{names[best_single]}]")
    if kat_price:
        apr = ev_optimal * EPOCHS_PER_YEAR / (power * kat_price) * 100
        print(f"implied voter APR (optimal):     {apr:,.1f}%  (KAT @ ${kat_price:.5f})")
    print()

    # largest-remainder rounding so the weights sum to exactly WEIGHT_PRECISION
    raw = {g: x / power * WEIGHT_PRECISION for g, x in alloc.items() if x > 0}
    weights = {g: int(v) for g, v in raw.items()}
    for g in sorted(raw, key=lambda g: raw[g] - weights[g], reverse=True)[: WEIGHT_PRECISION - sum(weights.values())]:
        weights[g] += 1
    weights = {g: w for g, w in weights.items() if w > 0}
    print(f"targets for vote() on AddressGaugeVoter {GAUGE_VOTER}")
    for g, wgt in sorted(weights.items(), key=lambda kv: -kv[1]):
        print(f"  {wgt / WEIGHT_PRECISION:>7.2%}  {g}  # {names[g]}")

    if not args.send:
        return
    print()
    if not voting_active:
        print("vote window is CLOSED - not sending")
        return
    vote_tuples = [(w, g) for g, w in sorted(weights.items(), key=lambda kv: -kv[1])]
    if not args.yes:
        answer = input(f"send vote() with these {len(vote_tuples)} targets from {voter_address}? [y/N] ")
        if answer.strip().lower() not in ("y", "yes"):
            print("aborted")
            return
    send_vote(w3, voter, voter_address, vote_tuples)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        raise SystemExit("Aborted") from None
    except Exception as exc:
        # Provider errors can contain a credential-bearing RPC URL. Do not echo them.
        raise SystemExit(
            f"ERROR ({type(exc).__name__}): operation failed. Check RPC connectivity, "
            "API availability, and (when sending) wallet funds and vote eligibility. "
            "If a transaction hash was printed, check it before retrying."
        ) from None
