# DNS for the home lab

The names `*.saradomin.ftm.dev.br` resolve in public DNS to Saradomin's LAN
address, `10.10.0.10`. Any resolver answers them, so the home network keeps
working when Saradomin is down. Blocky on Saradomin only filters ads.

## Names

Cloudflare holds a wildcard A record, `*.saradomin.ftm.dev.br`, pointing to
`10.10.0.10` and not proxied. The Gielinor repository manages it with Terraform
in `terraform/cloudflare/main.tf`. An explicit record under the same zone, such
as the Cloudflare Tunnel's `whoami.saradomin.ftm.dev.br`, takes precedence over
the wildcard.

Traefik serves the names on `10.10.0.10:443` through the K3s ServiceLB, with the
Let's Encrypt wildcard certificate that cert-manager manages in Gielinor.

## Away from home

Saradomin advertises the route `10.10.0.10/32` to the tailnet
(`my.tailscale.advertiseRoutes` in `hosts/saradomin/network.nix`). A device away
from home resolves a name through any DNS, receives `10.10.0.10` and reaches it
through the tunnel. The route covers Saradomin's address only; the rest of the
LAN stays unreachable from the tailnet.

Approve the route once in the Tailscale admin console under the Saradomin
machine's **Edit route settings**.

`tailscaled-set` applies the route and `--accept-routes` when `tailscaled`
starts. A switch that changes them does not restart `tailscaled`, so run
`sudo systemctl start tailscaled-set` afterwards.

Devices at home must reach Saradomin directly, not through the tunnel:

- Zaros never leaves home and refuses routes: the `tailscale` feature sets
  `--accept-routes=false` on every start unless a host sets
  `my.tailscale.acceptRoutes`. `checks.tailnet-routes` enforces this.
- On the phone and the MacBook, the Tailscale app disconnects on the home Wi-Fi
  through VPN On Demand. A device that keeps Tailscale on at home with routes
  accepted sends this traffic through a direct WireGuard connection on the LAN.

To confirm on Zaros:

```sh
getent hosts jellyfin.saradomin.ftm.dev.br   # 10.10.0.10
ip route get 10.10.0.10                       # dev enp12s0, not tailscale0
```

## Ad blocking

Blocky (`modules/features/services/blocky`) listens on `10.10.0.10:53`. It
forwards queries over DNS-over-HTTPS to Cloudflare and Quad9 and blocks the
OISD list. The configuration is declarative and Blocky keeps no state; to stop
blocking a domain, add it to `my.blocky.allowedDomains` and switch.

Port `10.10.0.10:4000` serves the Prometheus metrics at `/metrics` and Blocky's
REST API, which has no authentication and can pause blocking or flush the cache.

The firewall opens port 53 to the LAN and port 4000 to the K3s pod network.
`tailscale0` is a trusted interface, so tailnet peers reach both ports, as they
reach every other port on Saradomin.

## TP-Link Deco

1. Reserve `10.10.0.10` for Saradomin and `10.10.0.20` for Zaros. The
   `lan-hosts` aspect maps each machine's short name to its address in
   `/etc/hosts` on the other one.
2. In the Deco app, open **More > Advanced > DHCP Server** and set the primary
   DNS to `10.10.0.10`. Leave the secondary empty: clients use a secondary
   whenever they like, and those queries would skip the ad blocking.
3. Change the LAN DHCP DNS setting, not only the Deco WAN DNS setting.

Before maintenance that stops Saradomin, set the primary DNS to `1.1.1.1` and
renew the client leases. The names keep resolving; only ad blocking stops.
