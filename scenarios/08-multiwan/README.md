# Scenario 08: Multi-WAN Bonding, Smart Failover & Offload Guard

Automated regression suite for `doanduy_mwan`, `rpcd/doanduy.mwan`, PassWall/TProxy Multi-WAN coordination, Dual-Master Mesh Donor WAN integration, and Watchdog MSS clamping invariants.

## Coverage

- **CIDR & Auto-LAN Shift**: Bitwise overlap detection, collision-free RFC1918 LAN candidate selection, and safe-mode rollback journaling.
- **Transactional Offload & Routing**: Firewall4 flow-offloading state save/restore, owned routing-table reconciliation (`101..115`, `201..214`) without blind table flushes, and IPv6 leak guard (`block_leak` / Happy-Eyeballs Donor-only guard).
- **Dynamic Policy & Conntrack Hygiene**: Weighted `balance`/`sticky`/`failover` nftables generation (`table ip doanduy_mwan`), dynamic interface MTU change detection for monotonic MSS clamping, PassWall `ct mark` + dead-WAN IPv4 conntrack teardown, and 2s fast probe loop with 1s suspect cadence.
- **Watchdog MSS Coordination**: Ensures `smart_modem_watchdog.sh` defers to active `doanduy_mwan`/`fw4` MSS rules and strictly enforces monotonic `maxseg size > MSS` clamping without raising Flat-L2 tunnel MSS.

## Run

```sh
sh scenarios/08-multiwan/check-multiwan.sh
```
