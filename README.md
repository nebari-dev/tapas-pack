<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nebari-dev/tapas/main/brand/tapas-logo-white.svg">
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/nebari-dev/tapas/main/brand/tapas-logo.svg">
    <img src="https://raw.githubusercontent.com/nebari-dev/tapas/main/brand/tapas-logo.svg" alt="Tapas" width="362">
  </picture>
</p>

<p align="center"><b>Tapas on Nebari: the agent-first data science platform.</b></p>

> [!WARNING]
> **This pack and Tapas are experimental.** Values and resources may change between releases without a migration path, and neither has run in production yet. Use a test cluster.

A Nebari software pack for [Tapas](https://github.com/nebari-dev/tapas). It installs the javo chart and two `NebariApp` resources, so the nebari-operator routes Tapas's UI and apps hosts through the Envoy Gateway, gives them TLS, and creates Tapas's Keycloak client.

## Requirements

- A NIC cluster with nebari-operator `v0.1.2` or later, Envoy Gateway, cert-manager and Keycloak.
- The CloudNativePG operator, 1.30 or later. NIC installs it.
- DNS for two hosts, `javo.<domain>` and `javo-apps.<domain>` (a wildcard covers both).
- A CNI that enforces NetworkPolicy (k3s does): apps have no login of their own, and the policy keeps other pods out.

## Install

With Helm:

```sh
helm dependency build .
kubectl create namespace javo
kubectl label namespace javo nebari.dev/managed=true
helm install javo-pack . -n javo --set global.domain=example.com
```

With Argo CD, point an Application at this repository (`path: .`) with the same values, and set `managedNamespaceMetadata.labels: {nebari.dev/managed: "true"}` on the release namespace.

The one value to set is the cluster's domain ([examples/nebari-values.yaml](examples/nebari-values.yaml)):

```yaml
global:
  domain: example.com
```

From it and the release namespace the pack derives:

| What | Default |
|---|---|
| UI and apps hosts | `javo.<domain>`, `javo-apps.<domain>` |
| Keycloak issuer | `https://keycloak.<domain>/realms/nebari` |
| Keycloak client and its Secret | `<namespace>-javo`, `javo-oidc-client` (the operator creates both) |
| Tapas admins | Keycloak group `javo-admins`, with NIC's realm admin `admin` in it |
| Nebi (off) | `javo.config.nebi.enabled: true` uses nebi-pack's names when it is installed as release `nebi-pack` in namespace `nebi` |
| Database | Postgres made by CloudNativePG: Cluster `javo-db`, two instances, backed up nightly |
| Storage | the cluster's default StorageClass, one disk per person |

Set any of them to override it, for example `javo.config.urls.uiHost: hub.example.org` or more admins under `nebariapp.auth.keycloakGroups`. Everything else is the [javo chart's values](https://github.com/nebari-dev/tapas/blob/main/deploy/helm/javo/values.yaml), under `javo:`.

## Upgrading from 0.2.57 or earlier

Those versions kept the database in SQLite. This one starts on a new Postgres database, so an existing install must keep its own by setting this **before** it upgrades:

```yaml
javo:
  database:
    engine: sqlite
    postgres:
      cnpg:
        enabled: false
```

Without it `helm upgrade` refuses. Argo CD renders without seeing the cluster and cannot refuse: Tapas would start empty. The SQLite volume `javo-data` is kept either way.

## Docs

Tapas's documentation is at [javo.nebari.dev](https://javo.nebari.dev). Moving from the data science pack: [docs/replacing-data-science-pack.md](docs/replacing-data-science-pack.md).

## License

Apache-2.0
