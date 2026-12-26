#!/usr/bin/env bash
# Installs or upgrades KubeScope, together with a HashiCorp Vault for your kubeconfigs.
#
# It uses the current context of kubectl (kubectl config current-context).
#
#   curl -fsSL https://raw.githubusercontent.com/proofops-tech/KubeScope-online-docs/main/install.sh | bash
#
# Options, after "bash -s --":
#   --yes        do not ask
#   --no-vault   install no Vault; kubeconfigs are then stored in plain text
#   anything else goes to helm, for example: --set ingress.enabled=true
#
# You can run it again at any time. Finished steps are skipped.

set -euo pipefail

CHART="${KUBESCOPE_CHART:-oci://ghcr.io/proofops-tech/charts/kubescope-online}"
NS=kubescope
VNS=victoria
VPOD=victor-vault-0
VAULT_URL="http://victor-vault.${VNS}.svc:8200"
KEYS=vault-unseal-keys

say()  { echo "==> $*"; }
fail() { echo "ERROR: $*" >&2; exit 1; }

vault_exec() { kubectl exec -n "$VNS" "$VPOD" -- "$@"; }
# Keys and tokens go through stdin: the arguments of kubectl exec end up in audit logs.
# What comes from the stdin of vault_root goes on to vault.
vault_root() {
  { echo "$ROOT_TOKEN"; cat; } |
    kubectl exec -i -n "$VNS" "$VPOD" -- sh -c 'read -r VAULT_TOKEN; export VAULT_TOKEN; exec vault "$@"' sh "$@"
}

# Prints a field of the state of Vault. "vault status" fails while Vault is sealed.
vault_status() {
  { vault_exec vault status -format=json 2>/dev/null || true; } |
    awk -F': ' -v k="\"$1\"" '$1 ~ k {gsub(/[ ,]/, "", $2); print $2; exit}'
}

key_of() { kubectl -n "$VNS" get secret "$KEYS" -o jsonpath="{.data.$1}" | base64 -d; }

check_tools() {
  local tool v
  for tool in helm kubectl; do
    command -v "$tool" >/dev/null || fail "$tool is not installed."
  done
  v=$(helm version --template '{{.Version}}'); v=${v#v}
  local major=${v%%.*} minor=${v#*.}; minor=${minor%%.*}
  [ "$major" -gt 3 ] || { [ "$major" -eq 3 ] && [ "$minor" -ge 14 ]; } || fail "Helm 3.14 or later is needed. This is $v."
  kubectl get namespaces >/dev/null || fail "the cluster of the context $(kubectl config current-context 2>/dev/null || echo "(none)") does not answer, or you have no access to it. To use another: kubectl config use-context <name>"
}

confirm() {
  echo "Context:   $(kubectl config current-context 2>/dev/null || echo 'none')"
  echo "Cluster:   $(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null)"
  echo "KubeScope: $1"
  echo "Vault:     $2"
  [ "$YES" = 1 ] && return
  { : </dev/tty; } 2>/dev/null || fail "there is no terminal to ask on. Run it with --yes."
  local answer
  read -r -p "Continue? [y/N] " answer </dev/tty
  case "$answer" in y|Y|yes) ;; *) echo "Nothing was changed. To use another cluster: kubectl config use-context <name>"; exit 0 ;; esac
}

install_vault() {
  if ! kubectl -n "$VNS" get service victor-vault >/dev/null 2>&1; then
    kubectl get storageclass -o yaml | grep -q 'is-default-class: "true"' ||
      fail "the cluster has no default StorageClass, which Vault needs. Set one, or use --no-vault for a test."
    say "Installing Vault"
    helm install victor vault --repo https://helm.releases.hashicorp.com \
      --namespace "$VNS" --create-namespace -f - >/dev/null <<EOF
injector:
  enabled: false
server:
  standalone:
    enabled: true
    config: |
      storage "raft" {
        path    = "/vault/data"
        node_id = "${VPOD}"
      }
      listener "tcp" {
        address     = "[::]:8200"
        tls_disable = "true"
      }
      api_addr     = "${VAULT_URL}"
      cluster_addr = "https://victor-vault.${VNS}.svc:8201"
  dataStorage:
    enabled: true
    size: 1Gi
EOF
  fi
  say "Waiting for Vault"
  local i state=""
  for i in $(seq 150); do
    state=$(vault_status initialized)
    [ -n "$state" ] && break
    sleep 2
  done
  [ -n "$state" ] || fail "Vault does not start. See: kubectl -n $VNS describe pod $VPOD"
}

init_vault() {
  if [ "$(vault_status initialized)" != true ]; then
    say "Initializing Vault"
    # Vault shows its keys only once. Make sure first that they can be saved.
    kubectl -n "$VNS" get secret "$KEYS" >/dev/null 2>&1 &&
      fail "the Secret $KEYS in the namespace $VNS belongs to another Vault. Move it away first."
    kubectl -n "$VNS" create secret generic "$KEYS" --from-literal=check=1 --dry-run=server -o name >/dev/null ||
      fail "the Secret $KEYS cannot be created. Vault was not initialized."
    local out n saved=0
    out=$(vault_exec vault operator init -key-shares=5 -key-threshold=3)
    for n in 1 2 3 4 5; do
      if key_secret "$out" | kubectl create -f - >/dev/null; then saved=1; break; fi
      sleep 2
    done
    if [ $saved = 0 ]; then
      echo "The keys could not be saved in the cluster. This is the only copy. Keep it in a safe place:" >&2
      echo "$out" >&2
      fail "create the Secret $KEYS from these keys (key1 to key5, root-token), then run the script again."
    fi
  fi
  kubectl -n "$VNS" get secret "$KEYS" >/dev/null 2>&1 ||
    fail "this Vault was set up in another way: the Secret $KEYS is missing. Set it up by hand, see the README."
  if [ "$(vault_status sealed)" != false ]; then
    say "Unsealing Vault"
    local k
    for k in key1 key2 key3; do
      { key_of $k; echo; } | kubectl exec -i -n "$VNS" "$VPOD" -- sh -c 'read -r k; vault operator unseal "$k"' >/dev/null
    done
  fi
  ROOT_TOKEN=$(key_of root-token)
}

# The Secret with the keys, from the output of "vault operator init".
key_secret() {
  printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: %s\n  namespace: %s\nstringData:\n' "$KEYS" "$VNS"
  echo "$1" | awk '/^Unseal Key [1-5]:/ {sub(":", "", $3); printf "  key%s: \"%s\"\n", $3, $NF}
                   /^Initial Root Token:/ {printf "  root-token: \"%s\"\n", $NF}'
}

# Unseals Vault after a restart.
install_unsealer() {
  kubectl -n "$VNS" get cronjob vault-unsealer >/dev/null 2>&1 && return
  local image
  image=$(kubectl -n "$VNS" get pod "$VPOD" -o jsonpath='{.spec.containers[0].image}')
  kubectl apply -f - >/dev/null <<EOF
apiVersion: batch/v1
kind: CronJob
metadata:
  name: vault-unsealer
  namespace: ${VNS}
spec:
  schedule: "* * * * *"
  concurrencyPolicy: Forbid
  jobTemplate:
    spec:
      ttlSecondsAfterFinished: 30
      template:
        spec:
          restartPolicy: Never
          containers:
            - name: unsealer
              image: ${image}
              env:
                - name: VAULT_ADDR
                  value: "http://victor-vault:8200"
                - name: KEY1
                  valueFrom: { secretKeyRef: { name: ${KEYS}, key: key1 } }
                - name: KEY2
                  valueFrom: { secretKeyRef: { name: ${KEYS}, key: key2 } }
                - name: KEY3
                  valueFrom: { secretKeyRef: { name: ${KEYS}, key: key3 } }
              command: [sh, -c]
              args:
                - |
                  vault status >/dev/null 2>&1; code=\$?
                  if [ \$code -eq 2 ]; then
                    for k in "\$KEY1" "\$KEY2" "\$KEY3"; do vault operator unseal "\$k" >/dev/null; done
                    echo "Unsealed."
                  else echo "Nothing to do (code \$code)."; fi
EOF
}

prepare_vault() {
  say "Preparing Vault for KubeScope"
  local mounts auths
  mounts=$(vault_root secrets list -format=json)
  auths=$(vault_root auth list -format=json)
  echo "$mounts" | grep -q '"transit/"' || vault_root secrets enable transit >/dev/null
  vault_root read transit/keys/kubescope-key >/dev/null 2>&1 || vault_root write -f transit/keys/kubescope-key >/dev/null
  if ! echo "$mounts" | grep -q '"secret/"'; then
    vault_root secrets enable -path=secret kv-v2 >/dev/null
  elif ! vault_root read -field=options sys/mounts/secret | grep -q 'version:2'; then
    fail "secret/ in Vault is not a KV version 2 engine."
  fi
  # What is there already stays as it is.
  vault_root policy read kubescope >/dev/null 2>&1 || vault_root policy write kubescope - >/dev/null <<EOF
path "transit/encrypt/kubescope-key"  { capabilities = ["update"] }
path "transit/decrypt/kubescope-key"  { capabilities = ["update"] }
path "secret/data/kubescope/*"        { capabilities = ["create", "read", "update"] }
path "secret/metadata/kubescope/*"    { capabilities = ["delete"] }
EOF
  echo "$auths" | grep -q '"kubernetes/"' || vault_root auth enable kubernetes >/dev/null
  vault_root read auth/kubernetes/config >/dev/null 2>&1 ||
    vault_root write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc >/dev/null
  vault_root read auth/kubernetes/role/kubescope >/dev/null 2>&1 ||
    vault_root write auth/kubernetes/role/kubescope bound_service_account_names=kubescope-online \
      bound_service_account_namespaces="$NS" policies=kubescope ttl=24h >/dev/null 2>&1
}

main() {
  YES=0; local vault=1 args=() a
  for a in "$@"; do
    case "$a" in
      --yes) YES=1 ;;
      --no-vault) vault=0 ;;
      *) args+=("$a") ;;
    esac
  done
  check_tools

  local release own="" plan vplan
  release=$(helm list -n "$NS" -a -q | grep -x -e kubescope -e kubescope-online | head -1 || true)
  if [ -n "$release" ]; then
    plan="upgrade the installation $release"
    own=$(kubectl -n "$NS" get deployment kubescope-online -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="VAULT_ADDR")].value}' 2>/dev/null || true)
  else
    plan="new installation in the namespace $NS"
  fi
  if [ -n "$own" ] && [ "$own" != "$VAULT_URL" ]; then vault=0; vplan="unchanged, yours at $own"
  elif [ $vault = 0 ]; then vplan="not installed. Kubeconfigs are stored in plain text, unless there is one already"
  else vplan="in the namespace $VNS, installed and set up if needed"; fi
  confirm "$plan" "$vplan"

  if [ $vault = 1 ]; then install_vault; init_vault; install_unsealer; prepare_vault; fi

  say "Installing KubeScope"
  if [ -n "$release" ]; then
    helm upgrade "$release" "$CHART" -n "$NS" --reset-then-reuse-values ${args[@]+"${args[@]}"} >/dev/null
  else
    helm install kubescope-online "$CHART" -n "$NS" --create-namespace ${args[@]+"${args[@]}"} >/dev/null
  fi
  kubectl -n "$NS" rollout status deployment/kubescope-online --timeout=5m >/dev/null ||
    fail "KubeScope does not start. See: kubectl -n $NS get pods"

  echo
  say "KubeScope is ready. Open http://localhost:8080 while this command runs:"
  echo "    kubectl -n $NS port-forward svc/kubescope-online 8080:8080"
  echo
  echo "Sign in as devops. This shows the password:"
  echo "    kubectl -n $NS get secret kubescope-local-users -o jsonpath='{.data.devops}' | base64 -d; echo"
  if [ $vault = 1 ]; then
    echo
    echo "The Secret $KEYS in the namespace $VNS holds the keys of Vault. Save a copy in a safe"
    echo "place. Without them the kubeconfigs in Vault are lost."
  fi
}

# The whole script is read before anything runs, so a broken download does nothing.
main "$@" </dev/null
