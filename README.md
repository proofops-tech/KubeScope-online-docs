# KubeScope

KubeScope is a web application for operating Kubernetes clusters. You install it once with Helm, and your team uses it in the browser. It needs no agent in the clusters that it manages.

![List of pods with the details of a failing pod](images/pods-dark.png)

## Features

**See what is wrong**
- An overview of each cluster: failing workloads, alerts, events, CPU, memory, disks and volumes
- The cause at the top of the details: crash reason, exit code, number of restarts
- Logs, events and usage of pods, and disk usage of nodes and volumes
- Topology: which workloads, services, volumes, ConfigMaps and Secrets belong together, and which container of a pod uses which of them

**Work with resources**
- Search by label, column or expression: `app=web`, `status:failed`, `restarts:>5`, `-kube`
- Restart or delete several resources at once
- Remove unused container images from nodes
- A YAML editor that completes field names from the schema of your cluster, custom resources included
- Terminals with `kubectl` and `helm`, and shells in containers
- Web pages of pods and services, opened through KubeScope
- A [desktop app](#desktop-app) for macOS. It also works without a server, with the kubeconfigs on your computer

**Manage Helm**
- Find and install charts from your repositories, OCI registries or Artifact Hub
- Upgrade with a preview of the changes, roll back, or copy a release to another cluster

**Share it with a team**
- Sign in with [Active Directory](#sign-in-with-active-directory), with OpenID Connect, for example Keycloak, or with local users
- Users who sign in with Active Directory or OpenID Connect act with their own rights: the RBAC of each cluster decides. Local users are administrators and act with the rights of the saved kubeconfig
- Give groups viewer, editor or admin access to clusters, also by tag
- An audit log of changes
- API tokens for scripts, for example to add kubeconfigs from a CI job
- An [MCP server](#mcp-server), with which AI clients such as Claude Code look into your clusters, read-only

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

After you sign in, open **Settings > Clusters** and add a kubeconfig. Its account needs `cluster-admin`, or the rights that you want to use, plus `impersonate` on users and groups and `create` on `subjectaccessreviews`.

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
| `auth.oidc.enabled`, `issuerURL`, `clientID`, `groupsClaim` | `false` | Sign in with OpenID Connect. You can also set this in KubeScope under **Settings > Single sign-on** |
| `auth.ldap.enabled`, `servers`, `baseDN`, `bindUser`, `bindSecret`, `caSecret` | `false` | [Sign in with Active Directory](#sign-in-with-active-directory), instead of OpenID Connect |
| `auth.oidc.caSecret` | | Secret with `ca.crt` for an identity provider with a private CA |
| `auth.roles.admin.groups` | `[]` | Groups of the identity provider that manage KubeScope itself |
| `auth.localUsers.disabled` | `false` | Turn local users off. Set an admin group first |
| `terminal.enabled` | `true` | Cluster terminals, which run as pods in the namespace of KubeScope |
| `desktop.enabled` | same as `terminal.enabled` | Ports and `kubectl` of the [desktop app](#desktop-app) |
| `namespace` | `kubescope` | Must be the same as `--namespace` |
| `extraEnv` | | More environment variables, for example `VAULT_ADDR`, `HELM_HTTPS_PROXY`, `KUBESCOPE_DEBUG`. Without `VAULT_ADDR`, KubeScope looks for `victor-vault` in the namespace `victoria`. An empty `VAULT_ADDR` turns Vault off |

## Sign in with Active Directory

An admin sets it up in KubeScope: open **Settings > Single sign-on** and choose the tab **Active Directory**. One method of single sign-on is in use at a time. When you change it, everyone who signed in with the one before has to sign in again. Local users are not affected.

You need:

- the names of your domain controllers, as in their certificates. The connection is always encrypted: LDAPS on port 636, or StartTLS with `ldap://…`
- a service account: an ordinary domain user that may read users and groups
- the CA certificate of your company, if the domain controllers have certificates from it

Press **Test** with the name of a user before you save. It shows the groups that KubeScope would use. Then give these groups access under **Settings > Access to clusters**, and name the groups that manage KubeScope in `auth.roles.admin.groups`. On the same page, a local user can make a group or user **superadmin**: the same rights as a local user, in KubeScope and in every cluster.

- Users sign in as `kim`, `CORP\kim` or `kim@corp.example`. In the clusters they are `kubescope:kim`.
- Security groups of the domain count, also groups in groups. Groups that are built into Windows, and those of other domains, do not.
- After three wrong passwords, KubeScope refuses the account for 15 minutes without asking the directory, so that nobody can lock it there.
- KubeScope compares the signed-in users with the directory every 5 minutes. Whoever is disabled, or has another password or other groups, has to sign in again.

It was tested with a Samba Active Directory domain controller, and not yet with Windows Server.

### Microsoft Entra ID (Azure AD)

**This was not tested with a real Entra ID yet.** It uses the same OpenID Connect sign-in as Keycloak. On the tab **OpenID Connect**, enter your tenant ID and press **Fill in**. The page shows what to do in the Entra admin center.

- KubeScope uses app roles as groups. To give a role to a group, Entra ID P1 or higher is needed. Without it, give the roles to the users.
- The redirect URL must begin with `https`, or with `http://localhost`.

## API tokens

Scripts can manage KubeScope with a token. An admin creates it in KubeScope on the page **Settings**, under **API tokens**.

1. Enter a name, choose how long the token is valid, and press **Create token**.
2. Press **Copy example** and paste it into a terminal. The command is complete, with the token and the address of your KubeScope. It adds the cluster that `kubectl` uses now, and needs `jq`.

To try the requests in the browser, press **Try the API** next to **Create token**. The page sends them with your token, shows the answers, and gives you the same request for `curl` and JavaScript.

The token is shown only once. If you lose it, revoke it and create another. Keep it like a password: it has the rights of an admin for everything described here.

| Request | What it does |
|---|---|
| `GET /api/kubeconfigs` | List the saved kubeconfigs with their `id` |
| `POST /api/kubeconfigs` | Add one. JSON with `displayName`, `tag`, `description` and `kubeconfig` (the YAML as text) |
| `PUT /api/kubeconfigs/{id}` | Replace one. Same JSON. An empty `kubeconfig` keeps the saved one |
| `POST /api/kubeconfigs/preview` | Check one without saving it. For a file with several clusters, `parts` has their names |
| `DELETE /api/kubeconfigs/{id}` | Remove one |
| `GET /api/audit` | Read the audit log |

Send the token in the header `Authorization: Bearer <token>`. Access to clusters, rules by tag, signing users out and Helm repositories work too, with the same requests as the pages of KubeScope.

- A token cannot open terminals, read or change resources in clusters, change settings, or create and revoke tokens.
- A token cannot add kubeconfigs that sign in with a command, as those of EKS and GKE usually do, or that name files. Add the first kind on the page **Clusters**, or use a kubeconfig with a token or certificate in it.
- A file with several clusters is saved as one kubeconfig. To save only one cluster of it, add `cluster` with its name in the file to the JSON.
- Adding the same name again makes a second entry. Use `PUT` to replace one.
- A token keeps working when the admin who created it is no longer an admin. Revoke it on the same page.

## MCP server

AI clients such as Claude Code can read events, resources and pod logs of your clusters through KubeScope. They cannot change anything.

1. On the page **Settings**, under **Access to clusters**, give a group **viewer** access to the clusters, for example `ai-readers`. The group does not have to exist anywhere else.
2. Under **API tokens**, choose **MCP token**, enter a name and the group, and press **Create token**.
3. Press **Copy example** and run the command. It adds KubeScope to Claude Code. For other clients, use the address of your KubeScope with `/mcp` at the end and the header `Authorization: Bearer <token>`.

- The token sees what its groups may see: the RBAC of each cluster decides.
- With a group of superadmins, the token reads every cluster without further access. Only a superadmin or a local user can create it, and it is valid for 7 days at most.
- The content of Secrets and ConfigMaps is never sent, only the names of their keys.
- What the client reads goes to its AI model. Logs, events and environment variables written into a pod can hold sensitive data.
- Clients that can only connect with OAuth do not work.

## Upgrade

Run the line from **Install** again. It upgrades KubeScope and keeps your settings and data. If you use another Vault, it stays as it is.

Kubeconfigs that were saved in plain text stay so. KubeScope marks them on the page **Clusters**. Open each with **Edit** and save it to move it to Vault.

Version 1.21.0 removes images that no container uses from your nodes, before their disks are full:

- On the page **Nodes**, select one or more nodes and press **Clean up images…**. KubeScope lists the unused images with their sizes. Clear the selection of those that you want to keep, and press **Remove**.
- What a container started to use meanwhile is skipped. At the end you see the use of each disk before and after.
- Images of cron jobs and of older versions are in the list too. Keep those that your registry does not have any more.
- It needs the same rights as a **Node Shell**. A pod runs `crictl` of the node and is removed at once, so nothing stays on the nodes. Nodes without a shell or `crictl`, such as those of Talos, are not supported.
- To do this automatically, set `imageGCHighThresholdPercent` or `imageMaximumGCAge` of the kubelet.

Version 1.20.3 opens a **Node Shell** only for users who may change the nodes of the cluster, such as those with **admin** access, and local users. Before, the button was hidden from others, but an editor could open one through the API. What editors can do with pods of their own is still decided by the RBAC and Pod Security of the cluster.

Version 1.20.2 opens the shell of the node itself with **Node Shell**, with the files, processes and programs of the node, such as `systemctl`, `journalctl` and `crictl`. Before, it was the shell of a container that only shared the processes and the network of the node. On nodes without a shell, such as those of Talos, KubeScope says so and opens that container as before, with the files of the node in `/host`. An image of your own for node shells needs `sh` and `nsenter`.

Version 1.20.1 splits the card of the volumes in **Overview** into **Volumes** and **NFS (shared)**, each with its number of claims, size and use. Other network shares, such as CephFS and SMB, count as NFS there. **Disk used** is the use of a whole disk that many volumes share, and replaces the bar **Shared**.

Version 1.20.0 shows in **Overview** how full the disks and volumes of the whole cluster are, next to CPU and memory:

- **Disks of the nodes** is the sum of the disks of all nodes. Network shares that are mounted on nodes are left out when a node-exporter or Prometheus says where the disks are mounted, since each node would count them again. When some nodes do not answer, the card says of how many the sum is.
- **Volumes (PVC)** has the number, size and use of the claims. For claims on a disk that many volumes share, such as NFS, only the use of the whole disk is known. It has a bar of its own, **Shared**.
- The five cards are in one line, also in a window of 1024 px.

Version 1.19.0 installs and upgrades charts from a file, for servers that cannot reach the chart repository, for example behind a proxy with a company certificate:

- Choose **Upload file** when you install a chart or press **Upgrade chart…**, and take the `.tgz` from your computer. It must contain its sub-charts, as the files of `helm pull` do. At most 10 MB.
- KubeScope does not store the file. The audit log has its name, version and SHA-256.
- ingress-nginx refuses requests over 1 MB unless you set the annotation `nginx.ingress.kubernetes.io/proxy-body-size`, for example to `20m`.
- After you sign in, a cluster opens at once. Before, its page could stay at **Reading** for up to 3 minutes.

Version 1.18.2 lists all clusters with a problem in one place on the page **Access to clusters**, each with **Retry**. Before, the button could be missing until you loaded the page again. When you open the page or press **Refresh**, KubeScope does not ask clusters any more that it found unreachable.

Version 1.18.1 does not keep trying to apply rules by tag in clusters that cannot be reached, for example behind a firewall. One failed connection stops it, and before it tried every minute. **Settings > Access to clusters** lists these clusters with the reason. Press **Retry** when the cluster can be reached. Until then, changes of the rules do not reach it, also when they take access away. A restart of KubeScope or another kubeconfig file tries once.

Version 1.18.0 has all settings in one place:

- **Settings**, at the bottom of the sidebar, has a page each for the clusters, their options, access, single sign-on, API tokens, Helm repositories and the audit log. Before, clusters, settings and single sign-on had a button each. Old links still work.
- Users who do not manage KubeScope see only the page **Clusters** there.
- **Connect Cluster** opens the tab of a cluster that is open already, and does not connect it once more.
- When you go to another page while a cluster connects, KubeScope does not take you back.
- The theme, your name and **Sign out** are at the bottom of the sidebar.

Version 1.17.1:

- Amounts are readable everywhere: the memory of a node is `123 Gi` and not `129475632Ki`. The original is in the tooltip of the tables.
- The side window of a ResourceQuota lists all its resources with their use in percent, and that of a LimitRange shows its numbers.
- The disks of a node show where they are mounted when the node has a node-exporter, also without Prometheus.
- When nothing says where the disks are mounted, though the cluster has a node-exporter or Prometheus, the side window of the node says why.
- Prometheus is found in every namespace and by an answer to a query. Before, with the Helm chart of Prometheus, KubeScope could take its Pushgateway for it, and showed no history and no mounts.
- A disk of a node that is 95% full is a problem, and not only coming up. Disk pressure covers only the disks of the kubelet, not a partition of etcd, for example.

Version 1.17.0 shows the state of a cluster at a glance:

- **Overview** begins with the state of the cluster and what is wrong, the worst first. Click a problem to open the resource. Pods are put together under their workload with the cause, and what passes by itself, such as a rollout, is not listed. When the API server does not answer, that is shown too.
- **Alerts** has the same list. Restarts count only while they go on, and what failed once is soon listed as past. Advice for etcd does not make a cluster critical any more.
- **Coming up:** certificates in use that expire within 21 days, disks and volumes that are nearly full, and nodes with little room for new pods.
- **Nodes:** how full the CPU, memory and disks of each node are, and disk pressure. All partitions of a node are found, also without Prometheus.
- Warning events that no problem is about are put together by their cause.
- **Clusters** shows the state of each connected cluster, and lists the connected ones first. KubeScope connects to no cluster for this. For the others it shows what you saw last.
- You see only problems of what you may list, and KubeScope says when that is not everything.

Version 1.16.2 shows in the topology on which node each pod runs. Click a pod to open its node. Nodes can be opened from **Relationships** too, which did nothing before.

Version 1.16.1 puts the network column of the topology next to the containers. The line of a Service that ends at the pod is dashed.

Version 1.16.0 shows containers in the topology:

- Each pod has its containers next to it, also init containers and sidecars, with their state. Lines show which container uses which ConfigMap, Secret and volume claim. Click one to see how: as which environment variable, from which key, or mounted at which path.
- The topology of a Deployment, StatefulSet, DaemonSet or Job shows the ConfigMaps, Secrets and claims too. That of a ConfigMap or Secret also shows pods of Jobs and pods without a workload.
- A Service leads to the container that declares its target port. When no container declares it, the line ends at the pod.
- A Service is found by the labels of the pods now. Before, the topology of a Deployment left out Services that select only some of them, and that of a DaemonSet or ReplicaSet had none.
- With more than 20 pods the containers start hidden. Turn on **Containers** at the top.

Version 1.15.1 fixes **Do the same for the other registered clusters**: some clusters did not follow the choice, and nothing could be saved. The page now says which cluster still needs a choice, and why.

Version 1.15.0:

- A kubeconfig with several clusters, pasted or uploaded on the page **Clusters**, becomes one kubeconfig for each cluster. Each has only the credentials of its own cluster. Kubeconfigs that are saved already stay as they are, and so does a file that you replace with **Edit**.
- When a cluster with the same server address is registered already, KubeScope warns and asks whether to overwrite it or to keep both. You choose whether it keeps its name, tags and description, and can use one choice for all of them.

Version 1.14.0:

- The roles behind **viewer** and **editor** access follow the version of KubeScope by themselves. After this upgrade, viewers in all clusters can read volume snapshots. Clusters whose kubeconfig signs in with a command, such as those of EKS, follow when somebody opens them.
- The page **Access to clusters** says when a lower access does not lower anything, because a rule or something outside of KubeScope gives a higher one.

Version 1.13.0:

- An MCP token for a group of superadmins reads every cluster, without access given in each. Only a superadmin or a local user can create one, and it is valid for 7 days at most. Tokens from before do not change: create a new one.
- **viewer** and **editor** access include volume snapshots. In clusters where you gave access before, version 1.13.0 needs you to give it once more to update the roles. Version 1.14.0 does this by itself.
- The first password of `devops` is not written to the log of KubeScope any more. If you collect the logs of your clusters, change the password: the log of the first start has it.

Version 1.12.0 adds the [MCP server](#mcp-server): AI clients such as Claude Code read events, resources and pod logs of your clusters through KubeScope, with the rights that you give to a group.

Version 1.11.0:

- **Try the API:** a page that sends requests with an [API token](#api-tokens) and shows the answers.
- Clusters whose context has a slash in its name, as those of EKS, can be opened.
- An ID with an encoded slash in it, such as `..%2Fkubeconfigs%2F1`, is refused. Before, a request to remove a rule could remove a kubeconfig that way.

Version 1.10.1 adds pages and a search to the other lists of the settings: the cluster configuration, API tokens and Helm repositories.

Version 1.10.0:

- **Superadmin:** under **Settings > Access to clusters**, a local user can give SSO users and groups the same rights as a local user. They act in the clusters as KubeScope, not under their own name.
- **Argo CD and Flux:** the relationships of a resource show the application that deployed it, and the Git repository and path to change.
- The lists under **Access to clusters** have pages, a search and filters.

Version 1.9.0 shows what a resource belongs to. **Relationships** in the side window, and the topology, now go up to the custom resource of an operator and to the Helm release, and say which one to change so that a change lasts.

Version 1.8.1 adds checkboxes to the list on the page **Clusters**, so that an administrator can remove several kubeconfigs at once.

Version 1.8.0 finds kubeconfigs that do not work any more. An administrator presses **Check connections** on the page **Clusters**, sees why each one fails, and chooses which to remove. A cluster that is switched off or behind a closed VPN also shows as not reachable, and a removed kubeconfig cannot be brought back.

Version 1.7.1 shows the capacity of volumes in a uniform unit: `1.8 Ti` instead of `1953125000Ki`.

Version 1.7.0 adds the [sign-in with Active Directory](#sign-in-with-active-directory), and fixes two security problems of the sign-in with OpenID Connect. Upgrade if you use it:

- Groups whose names begin with `system:` are not used any more. Whoever could make a group `system:masters` at the identity provider was an administrator of every cluster. If you gave access to such a group, use another name.
- When you change the identity provider, everyone who signed in with the one before has to sign in again.

Version 1.6.0 adds a **New** button to more lists, for example for persistent volumes and storage classes. The side window always shows the links to the owner, the children and the topology of a resource.

Version 1.5.0 adds access for the [desktop app](#desktop-app). It is on if cluster terminals are on. To upgrade with it off:

```bash
curl -fsSL https://raw.githubusercontent.com/proofops-tech/KubeScope-online-docs/main/install.sh | bash -s -- --set desktop.enabled=false
```

Version 1.4.0 adds API tokens. They need the chart of the same version: if you change only the image, KubeScope cannot create tokens.

What changes from version 1.2 or earlier to 1.3.0:

- Saved kubeconfigs and local users are kept. Everyone has to sign in once more.
- If you upgrade with Helm only, use `--reset-then-reuse-values` and not `--reuse-values`. With `--reuse-values` the upgrade stops with an error, because the chart has new values.
- The chart installs the image of its own version instead of `latest`. If your values set `image.tag`, remove it.
- **OIDC users:** `auth.roles.editor` and `auth.roles.viewer` are gone. Only the groups in `auth.roles.admin.groups` manage KubeScope itself. If you turned local users off, set this value before you upgrade. Access to clusters comes from the RBAC of each cluster, and you can give it on the page **Settings > Access to clusters**.
- If a kubeconfig account may not `impersonate`, changes by OIDC users are refused.
- If `VAULT_ADDR` is set and Vault does not answer, KubeScope refuses to save kubeconfigs. Earlier versions could store them in plain text.

## Desktop app

KubeScope Desktop is KubeScope in a window of its own. You choose how to use it, and can change it at any time with **Connection > Choose server or this computer…** in the menu bar.

| | This computer | Your team's KubeScope |
|---|---|---|
| You need | kubeconfig files on your computer | the address of a KubeScope server |
| Clusters | those of the files in `~/.kube`, and of `KUBECONFIG` | those that your team added |
| Rights | what each kubeconfig allows | your own rights, as in the browser |

**On this computer** the app needs no server. It only reads your kubeconfig files, and connects to a cluster when you open it. Copies such as `.bak` and `.old` are left out. Terminals use the shell of your computer, with the cluster selected. `helm` comes with the app; for `kubectl` in a terminal, install it on your computer.

**With a server** the app adds what a browser cannot do:

- **kubectl:** use `kubectl`, `helm`, k9s or Lens on your computer with your rights in KubeScope. You need no kubeconfig of the clusters.

In both cases:

- **Ports:** connect a port of a pod or service to `localhost` on your computer.
- **Files:** save logs, tables and Helm values with a dialog.

With a server, ports and `kubectl` need KubeScope 1.5.0 or later on it.

### Install on macOS

You need macOS 12 or later, on Apple silicon or Intel. Quit KubeScope if it is open, then paste this into a terminal. It replaces a `KubeScope.app` that is already in **Applications**:

```bash
curl -fL -o /tmp/KubeScope-macos.zip https://github.com/proofops-tech/KubeScope-online-docs/releases/download/desktop-1.1.0/KubeScope-1.1.0-macos.zip &&
rm -rf /Applications/KubeScope.app &&
ditto -x -k /tmp/KubeScope-macos.zip /Applications &&
open /Applications/KubeScope.app
```

The app is not notarized by Apple. If you download the file with a browser instead, macOS blocks the app the first time. Open **System Settings > Privacy & Security** and press **Open Anyway**.

macOS asks whether KubeScope may find devices in your local network. Allow it if your clusters or your KubeScope server are there. You can change it in **System Settings > Privacy & Security > Local Network**.

At the first start, press **Use this computer**, or enter the address of your KubeScope that you open in the browser.

### Use kubectl with a server

Turn on **Connection > Use kubectl with these clusters** in the menu bar. The app adds a context `kubescope-<name>` for each cluster to your kubeconfig, and shows the file and a command to list them. The contexts work while the app is open and you are signed in, and are removed when you sign out or quit. Your other contexts and the current context stay as they are.

### Windows and Linux

The new app is not available for Windows and Linux yet. The [earlier releases](https://github.com/proofops-tech/KubeScope/releases) hold KubeScope 0.9.1 for macOS and Windows, an older application that does not have the features above.

## License

Copyright © ProofOps

KubeScope is proprietary software and free to use. Redistribution or modification without permission is not allowed.
