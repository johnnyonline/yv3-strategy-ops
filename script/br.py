from brownie import Contract

TEAM = "0xD7517990fa00E33c14AC75337c1F78D624edF2b1"  # vaults
YVUSDC = "0xBe53A109B494E5c9f97b9Cd39Fe969BE68BF6204"
FUNDING = "0xbCc932e4750C3E465A7E54A06A34F9EdF8f6116b"
EXECUTOR = "0xac7D4A37Ba61C2CAc7f64d3e2b5773D85613Fe7b"
TOTAL_USDC = 208_000 * 10**6  # Total request in USDC base units (6 decimals).
PERIOD = 4
DURATION = 12 * 7 * 24 * 60 * 60


def main():
    assert TOTAL_USDC, "Set TOTAL_USDC"

    funding = Contract(FUNDING)
    executor = Contract(EXECUTOR)
    vault = Contract(YVUSDC)

    # Convert USDC base units (6 decimals) to yvUSDC-1 shares.
    shares = vault.convertToShares(TOTAL_USDC)
    assert shares > 0

    # Encode period 4: Oct 15, 2026 to Jan 7, 2027, with 84-day vesting.
    calldata = funding.approve.encode_input(
        TEAM,      # team
        PERIOD,    # period
        YVUSDC,    # token
        shares,    # amount
        DURATION,  # duration
    )

    # Print the execution script to paste into the DAO proposal form.
    script = executor.script(FUNDING, calldata)
    print(script)
    return script
