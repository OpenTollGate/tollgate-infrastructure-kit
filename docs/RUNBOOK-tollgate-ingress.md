# Runbook — testnut mint and the tollgate-ingress control plane

This is the test-only stack:

- **`testnut.<BASE_DOMAIN>`** — a separate `cdk-mintd` with a fakewallet. It is
  next to the production mint but never shares its mnemonic, data, or ports.
- **`ingress.<BASE_DOMAIN>`** — the `tollgate-ingress` control plane, reachable
  only with a bearer token. It settles Cashu against `testnut` through
  `cdk-cli`.

Both roles target a VPS host. On the reference deployment that host is
`testserver2`, which already runs the production CDK mint, strfry, and Caddy.

## Ports

| Service | Bind | Public |
|---|---|---|
| testnut REST | `127.0.0.1:8091` | `https://testnut.<BASE_DOMAIN>` |
| testnut management RPC | `127.0.0.1:50058` | no |
| tollgate-ingress | `127.0.0.1:8099` | `https://ingress.<BASE_DOMAIN>` |

`8090` is already used by the mint orchestrator on the reference host, so the
control plane uses `8099`.

## Deploy

```sh
cd ansible
ansible-playbook -i inventory/hosts.yml playbooks/deploy-testnut.yml \
  -e target_hosts=vps2 -e base_domain=example.com

ansible-playbook -i inventory/hosts.yml playbooks/deploy-tollgate-ingress.yml \
  -e target_hosts=vps2 -e base_domain=example.com \
  -e tollgate_ingress_mint=https://testnut.example.com
```

Pass the token explicitly on the first run if you do not want the role to
generate one:

```sh
-e tollgate_ingress_token="$(openssl rand -hex 32)"
```

The role writes `/etc/tollgate/ingress.env` (0600) and reuses the token on
later runs. Read it with:

```sh
sudo grep TOLLGATE_INGRESS_TOKEN /etc/tollgate/ingress.env
```

## Verify

```sh
curl -fsS https://testnut.example.com/v1/info
curl -fsS https://ingress.example.com/health

# Unauthenticated API calls must fail.
curl -s -o /dev/null -w '%{http_code}\n' https://ingress.example.com/v1/providers
# 401

curl -fsS -H "Authorization: Bearer $TOKEN" \
  https://ingress.example.com/v1/providers
```

Mint and receive a test token:

```sh
CDK=/usr/local/bin/cdk-cli
$CDK -w /tmp/client mint https://testnut.example.com 1
printf '1\n' | $CDK -w /tmp/client send > /tmp/token
$CDK -w /tmp/ingress-wallet receive --allow-untrusted "$(cat /tmp/token)"
```

## Files

| Path | Purpose |
|---|---|
| `/opt/tollgate/mints/testnut/data/config.toml` | testnut mint config |
| `/opt/tollgate/mints/testnut/.env` | testnut mnemonic (0600) |
| `/opt/tollgate/mints/testnut/mint_key` | mnemonic backup (0600) |
| `/etc/caddy/testnut.caddy` | testnut vhost |
| `/opt/tollgate/ingress/src` | pinned control-plane checkout |
| `/opt/tollgate/ingress/venv` | Python environment |
| `/opt/tollgate/ingress/ingress.db` | control-plane SQLite |
| `/opt/tollgate/ingress/cdk-wallet` | redemption wallet (0700) |
| `/opt/tollgate/ingress/cdk-redeem.sh` | `CommandCashuGateway` adapter |
| `/etc/tollgate/ingress.env` | bearer token + adapter env (0600) |
| `/etc/caddy/ingress.caddy` | ingress vhost |

## Security

- The API refuses to start without `TOLLGATE_INGRESS_TOKEN`. `/health` is the
  only unauthenticated route.
- testnut is a fakewallet mint: no real sats, no production keys.
- The control-plane wallet is separate from the mint and from clients.
- Keep the management port on loopback; expose only Caddy TLS.
