# KubeScope

KubeScope is a web application for operating Kubernetes clusters. You install it once with Helm, and your team uses it in the browser. It needs no agent in the clusters that it manages.

![List of pods with the details of a failing pod](images/pods-dark.png)

## Features

**See what is wrong**
- An overview of each cluster: failing workloads, alerts, events, CPU and memory
- The cause at the top of the details: crash reason, exit code, number of restarts
- Logs, events and usage of pods, and disk usage of nodes and volumes
- Topology: which workloads, services, volumes, ConfigMaps and Secrets belong together

**Work with resources**
- Search by label, column or expression: `app=web`, `status:failed`, `restarts:>5`, `-kube`
- Restart or delete several resources at once
- A YAML editor that completes field names from the schema of your cluster, custom resources included
- Terminals with `kubectl` and `helm`, and shells in containers
- Web pages of pods and services, opened through KubeScope

**Manage Helm**
- Find and install charts from your repositories, OCI registries or Artifact Hub
- Upgrade with a preview of the changes, roll back, or copy a release to another cluster

**Share it with a team**
- Sign in with OpenID Connect, for example Keycloak, or with local users
- Users who sign in with OpenID Connect act with their own rights: the RBAC of each cluster decides. Local users are administrators and act with the rights of the saved kubeconfig
- Give groups viewer, editor or admin access to clusters, also by tag
- An audit log of changes
- API tokens for scripts, for example to add kubeconfigs from a CI job

**Operate**
- Drain nodes, compact and defragment etcd, see Velero backups
- Dark and light theme

## Install

You need a Kubernetes cluster with amd64 nodes and a default StorageClass, plus `kubectl` and Helm 3.14 or later on your computer.

**KubeScope is installed in the cluster of the current context in `~/.kube/config`** (or in the file that `KUBECONFIG` names). Check first that it is the right one:

```bash
kubectl config current-context
```

If not, list the contexts and choose another:

```bash
kubectl config get-contexts
kubectl config use-context <name>
```

Then copy and paste this line:

```bash
curl -fsSL https://raw.githubusercontent.com/proofops-tech/KubeScope-online-docs/main/install.sh | bash
```

The script shows the context and the address of the cluster, and asks before it changes anything. Then it installs HashiCorp Vault in the namespace `victoria`, sets it up, and installs KubeScope in the namespace `kubescope`. At the end it prints the commands to open KubeScope and to show the password.

After you sign in, choose **Connect Cluster** and add a kubeconfig. Its account needs `cluster-admin`, or the rights that you want to use, plus `impersonate` on users and groups and `create` on `subjectaccessreviews`.

The keys of Vault are saved in the Secret `vault-unseal-keys` in the namespace `victoria`, so that Vault can be unsealed after a restart. Whoever can read this Secret can open Vault. **Save a copy of the keys in a safe place. Without them the kubeconfigs in Vault are lost.**

### Options

Add options after `bash -s --`. Everything that the script does not know goes to Helm:

```bash
curl -fsSL https://raw.githubusercontent.com/proofops-tech/KubeScope-online-docs/main/install.sh | bash -s -- --set terminal.enabled=false
```

| Option | Meaning |
|---|---|
| `--yes` | Do not ask |
| `--no-vault` | Install no Vault. KubeScope then stores your kubeconfigs **in plain text** in the cluster. Use this only for tests |

### Install with Helm only

```bash
helm install kubescope-online oci://ghcr.io/proofops-tech/charts/kubescope-online \
  --namespace kubescope --create-namespace
```

KubeScope uses the Vault at `victor-vault` in the namespace `victoria` if it is there, and stores kubeconfigs in plain text if not. For your own Vault, enable a Transit engine with the key `kubescope-key`, a KV version 2 engine at `secret`, and Kubernetes authentication. Then create the policy and the role:

```bash
vault policy write kubescope - <<'EOF'
path "transit/encrypt/kubescope-key"  { capabilities = ["update"] }
path "transit/decrypt/kubescope-key"  { capabilities = ["update"] }
path "secret/data/kubescope/*"        { capabilities = ["create", "read", "update"] }
path "secret/metadata/kubescope/*"    { capabilities = ["delete"] }
EOF
vault write auth/kubernetes/role/kubescope \
  bound_service_account_names=kubescope-online \
  bound_service_account_namespaces=kubescope \
  policies=kubescope ttl=24h
```

Give its address to Helm in a values file, with `-f values.yaml`:

```yaml
extraEnv:
  - name: VAULT_ADDR
    value: "http://vault.example.svc:8200"
  - name: VAULT_ROLE
    value: "kubescope"
```

## Settings

| Value | Default | Meaning |
|---|---|---|
| `ingress.enabled`, `ingress.host` | `false` | Publish KubeScope through an Ingress |
| `tls.enabled`, `tls.secretName` | `false` | Serve HTTPS from the pod |
| `auth.oidc.enabled`, `issuerURL`, `clientID`, `groupsClaim` | `false` | Sign in with OpenID Connect. You can also set this in KubeScope on the page **Settings** |
| `auth.oidc.caSecret` | | Secret with `ca.crt` for an identity provider with a private CA |
| `auth.roles.admin.groups` | `[]` | OIDC groups that manage KubeScope itself |
| `auth.localUsers.disabled` | `false` | Turn local users off. Set an admin group first |
| `terminal.enabled` | `true` | Cluster terminals, which run as pods in the namespace of KubeScope |
| `namespace` | `kubescope` | Must be the same as `--namespace` |
| `extraEnv` | | More environment variables, for example `VAULT_ADDR`, `HELM_HTTPS_PROXY`, `KUBESCOPE_DEBUG`. Without `VAULT_ADDR`, KubeScope looks for `victor-vault` in the namespace `victoria`. An empty `VAULT_ADDR` turns Vault off |

## API tokens

Scripts can manage KubeScope with a token. An admin creates it in KubeScope on the page **Settings**, under **API tokens**.

1. Enter a name, choose how long the token is valid, and press **Create token**.
2. Press **Copy example** and paste it into a terminal. The command is complete, with the token and the address of your KubeScope. It adds the cluster that `kubectl` uses now, and needs `jq`.

The token is shown only once. If you lose it, revoke it and create another. Keep it like a password: it has the rights of an admin for everything described here.

| Request | What it does |
|---|---|
| `GET /api/kubeconfigs` | List the saved kubeconfigs with their `id` |
| `POST /api/kubeconfigs` | Add one. JSON with `displayName`, `tag`, `description` and `kubeconfig` (the YAML as text) |
| `PUT /api/kubeconfigs/{id}` | Replace one. Same JSON. An empty `kubeconfig` keeps the saved one |
| `DELETE /api/kubeconfigs/{id}` | Remove one |
| `GET /api/audit` | Read the audit log |

Send the token in the header `Authorization: Bearer <token>`. Access to clusters, rules by tag, signing users out and Helm repositories work too, with the same requests as the pages of KubeScope.

- A token cannot open terminals, read or change resources in clusters, change settings, or create and revoke tokens.
- A token cannot add kubeconfigs that sign in with a command, as those of EKS and GKE usually do, or that name files. Add the first kind on the page **Clusters**, or use a kubeconfig with a token or certificate in it.
- Adding the same name again makes a second entry. Use `PUT` to replace one.
- A token keeps working when the admin who created it is no longer an admin. Revoke it on the same page.

## Upgrade

Run the line from **Install** again. It upgrades KubeScope and keeps your settings and data. If you use another Vault, it stays as it is.

Kubeconfigs that were saved in plain text stay so. KubeScope marks them on the page **Clusters**. Open each with **Edit** and save it to move it to Vault.

Version 1.4.0 adds API tokens. They need the chart of the same version: if you change only the image, KubeScope cannot create tokens.

What changes from version 1.2 or earlier to 1.3.0:

- Saved kubeconfigs and local users are kept. Everyone has to sign in once more.
- If you upgrade with Helm only, use `--reset-then-reuse-values` and not `--reuse-values`. With `--reuse-values` the upgrade stops with an error, because the chart has new values.
- The chart installs the image of its own version instead of `latest`. If your values set `image.tag`, remove it.
- **OIDC users:** `auth.roles.editor` and `auth.roles.viewer` are gone. Only the groups in `auth.roles.admin.groups` manage KubeScope itself. If you turned local users off, set this value before you upgrade. Access to clusters comes from the RBAC of each cluster, and you can give it on the page **Settings > Access to clusters**.
- If a kubeconfig account may not `impersonate`, changes by OIDC users are refused.
- If `VAULT_ADDR` is set and Vault does not answer, KubeScope refuses to save kubeconfigs. Earlier versions could store them in plain text.

## Desktop version

The [releases](https://github.com/proofops-tech/KubeScope/releases) hold KubeScope 0.9.1 for macOS and Windows. It is the earlier desktop application and does not have the features above.

## License

Copyright © ProofOps

KubeScope is proprietary software and free to use. Redistribution or modification without permission is not allowed.
