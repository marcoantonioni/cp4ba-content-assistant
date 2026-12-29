# Content Assistant – Installation steps performed by `cp4ba-content-assistant.sh` (deep call analysis)

**Created:** 2026-12-26T09:04:17Z  
**Script:** `cp4ba-content-assistant/scripts/cp4ba-content-assistant.sh` (2674 lines, 61 functions)  
**Invocation:** `./cp4ba-content-assistant.sh -c <properties-file> -k install|remove`  
**Related:** [`recipe-name-content-assistant.md`](recipe-name-content-assistant.md), [`knowledge-content-assistant.md`](../knowledge-bases/knowledge-content-assistant.md)

> Warning convention: `--THIS SECTION MUST BE UPDATED--` marks points that cannot be confirmed from the script alone.  
> Line numbers refer to the script as analysed on the creation date. The script is work in progress (README 2026-12-24).

---

## 1. Reading guide and conventions

### 1.1 Return-code semantics that are easy to misread

| Function | Returns `0` when | Returns `1` when | Note |
|---|---|---|---|
| `resourceExist ns type name` (l.118) | resource **NOT found** | resource **found** | Inverted w.r.t. the usual shell convention. Callers test `$? -eq 1` for "exists" and `$? -eq 0` for "missing". |
| `namespaceExist ns` (l.130) | namespace **NOT found** | namespace **found** | Same inversion. |
| `graphQlIsGenAIEnabled` (l.191) | not configured / error / missing ids | `GenaiEmbeddingModelName` already has a value | |
| `graphQlEnableGenAI` (l.253) | already configured (skipped) **or** updated OK | missing args or mutation error | The caller cannot tell "skipped" from "updated" (see §8.7). |
| `verifyTextExtractionNotAlreadyInserted` (l.2251) | not inserted / cannot verify | a TIPD entry already exists | |
| `_waitDeploymentReady` (l.1177) | never | **always** returns `1` after success | return value is ignored by every caller |

### 1.2 Global state shared by functions (no `local` is used except `_ERR` in two functions)

| Variable | Set by | Used by |
|---|---|---|
| `_CFG`, `_CMD`, `_FORCE` | option parsing (l.57) | main, `createGlobalCACert` (`-c $_CFG`) |
| `_INST_TMP_FOLDER` | `setTemporaryFolder` | certificate/PEM/cookie/package temp files |
| `_CLUSTER_DOMAIN` | `getClusterDomain` | every URL `cpd-<ns>.apps.<domain>` |
| `IAM_ACCESS_TK`, `ZEN_TK` | `getAdminZenToken` | every GraphQL/Navigator REST call (`Authorization: Bearer`) |
| `CP4BA_INST_CACMS_PACKAGE_FOLDER`, `_IS_DYNAMIC_PACKAGE`, `_TMP_PCKG_FOLDER` | `downloadOrVerifyPackage` | `createResourceFromFile`, `updateNamespaceAndCreateResourceFromFile`, `removeDynamicPackage` |
| `_OS_NAME`, `_OS_ID`, `_CLASS_NAME` | loops in `cacmsActivateContentAssistantGenAI`, `cacmsConfigureEnhPermTextExtraction` and callees | callees read them as globals (e.g. `graphQlIsGenAIEnabled` reads `_OS_ID`; `cacmsEnableWatsonxExtractionAction` logs `_CLASS_NAME` set earlier by `cacmsEnablePermanentTextExtraction`) |
| `_GENAI_PROPERTIES` | `graphQlIsGenAIEnabled` | `graphQlEnableGenAI` (to print existing values) |
| `_DNAME`, `_DESKTOP_NAMES` | desktop loops | `updateDesktopLayoutForGenaiAgentRepositorySearch` |
| `url`, `RESPONSE`, `_DATA` | every REST function | overwritten at each call |

### 1.3 Output capture caveat

`graphQlGetObjectStoreIdByName`, `graphQlQueryDocumentClass`, `cacmsFindExistingEnhPermTextExtraction` return their result with `echo` and are called inside `$(...)`; they therefore must not print anything else on stdout.

---

## 2. Top-level flow (main program, l.2631-2673)

```mermaid
flowchart TD
    A["Start"] --> B["getopts c k f"]
    B --> C{"-c given?"}
    C -- no --> C1["usage, exit 1"]
    C -- yes --> D["source properties file"]
    D --> E["resolve _SCRIPT_DIR, source cp4ba-logger logger.sh, log defaults"]
    E --> F["log_msg banner"]
    F --> G["setTemporaryFolder"]
    G --> H["checkPrerequisites"]
    H --> I["getClusterDomain"]
    I --> J{"_CMD"}
    J -- install --> K{"CP4BA_INST_CACMS_INSTALL = true"}
    K -- no --> K1["log_warning, exit 0"]
    K -- yes --> L["getAdminZenToken"]
    L --> M["downloadOrVerifyPackage"]
    M --> N["cacmsSetup"]
    N --> O["waitDeploymentsAndJobs"]
    O --> P["cacmsAIServiceSetup"]
    P --> Q["removeDynamicPackage"]
    Q --> Z["exit 0"]
    J -- remove --> R["cacmsRemoveResources"]
    R --> Z
    J -- other --> X["log_error Command -k not valid, usage, exit 1"]
```

---

## 3. Complete call tree (nested calls)

Legend: `[loop]` = unbounded wait, `[x2]` = called twice, `(unused)` = defined but never called, `→` = shell/`oc`/`curl` side effect.

```
MAIN
├─ usage                                   (no -c, or invalid -k)
├─ setTemporaryFolder
├─ checkPrerequisites
│  ├─ namespaceExist
│  └─ resourceExist   [poll 60 x 5 s]       deployment <CR>-cpe-deploy
├─ getClusterDomain
├─ (install)
│  ├─ getAdminZenToken
│  ├─ downloadOrVerifyPackage
│  ├─ cacmsSetup
│  │  ├─ createGlobalCACert                  → ../../cp4ba-installations/scripts/cp4ba-create-certificates.sh
│  │  ├─ createDefaultCACert
│  │  ├─ installCACMSOperator
│  │  │  ├─ createResourceFromFile  x5       crd, service_account, role, role_binding, catalogsource
│  │  │  ├─ updateNamespaceAndCreateResourceFromFile  operator_group (only if no OperatorGroup)
│  │  │  ├─ updateNamespaceAndCreateResourceFromFile  subscription
│  │  │  └─ [loop] wait pod ibm-content-assistant-operator Running
│  │  ├─ createCACMSSecrets
│  │  ├─ waitOpenSearchClusterReady          [4 unbounded loops]
│  │  ├─ sleep 5
│  │  ├─ createCACMSCluster
│  │  └─ waitCACMSClusterReady               [60 x 1 s, silent timeout]
│  ├─ waitDeploymentsAndJobs
│  │  ├─ _waitDeploymentReady  x4            cpe, navigator, graphql, cmis
│  │  │  └─ resourceExist      [loop]
│  │  ├─ [loop 5 s] find job *case-init-job*
│  │  └─ _waitJobCompleted
│  │     └─ resourceExist      [loop]
│  ├─ cacmsAIServiceSetup
│  │  ├─ cacmsCreateProvidersConfigSecrets
│  │  ├─ cacmsDeployAIServices
│  │  │  └─ resourceExist x2
│  │  ├─ waitAIServicesDeploymentReadiness   (stub, sleep 30)
│  │  ├─ cacmsConfigureAIServicesSupportExtMCPClients
│  │  │  └─ cacmsCreateMcpConfigMap
│  │  ├─ cacmsAIServicesSetupMetadataPluginDesktops
│  │  │  ├─ cacmsCheckPackages
│  │  │  ├─ cacmsExtractPackages
│  │  │  ├─ cacmsAIServicesMetadataCopyToCPEPod
│  │  │  ├─ cacmsAIServicesPluginCopyToNAVPod
│  │  │  │  └─ _waitDeploymentReady (navigator)
│  │  │  ├─ cacmsConfigureNavigator
│  │  │  │  ├─ _waitDeploymentReady (navigator)
│  │  │  │  ├─ sleep 30
│  │  │  │  ├─ configureGenAIAgentPlugin
│  │  │  │  ├─ configureGenAIPlugin
│  │  │  │  ├─ cacmsConfigureNavDesktops
│  │  │  │  │  └─ updateDesktopLayoutForGenaiAgentRepositorySearch  [x2 per desktop]
│  │  │  │  ├─ cacmsConfigureContentAssistantGuiArtifacts
│  │  │  │  ├─ cacmsAssociateMenusToDesktop
│  │  │  │  ├─ _restartAndWaitDeployment (navigator)
│  │  │  │  │  ├─ _restartDeployment
│  │  │  │  │  └─ _waitDeploymentReady
│  │  │  │  └─ sleep 30
│  │  │  └─ cacmsRemovePackage
│  │  ├─ cacmsRestartCmisGraphqlDeployments
│  │  │  ├─ _waitDeploymentReady (cpe)
│  │  │  ├─ _restartAndWaitDeployment (cmis)
│  │  │  ├─ _restartAndWaitDeployment (graphql)
│  │  │  └─ _waitDeploymentReady (navigator)
│  │  ├─ cacmsActivateContentAssistantGenAI       [per object store]
│  │  │  ├─ graphQlGetObjectStoreIdByName
│  │  │  ├─ graphQlEnableGenAI
│  │  │  │  └─ graphQlIsGenAIEnabled
│  │  │  ├─ graphQlQueryDocumentClass
│  │  │  ├─ graphQlEnableVectorIndexingSubs
│  │  │  └─ graphQlEnableSummarizationSubs
│  │  └─ cacmsConfigureEnhPermTextExtraction      [per object store]
│  │     ├─ graphQlGetObjectStoreIdByName
│  │     ├─ cacmsEnablePermanentTextExtraction
│  │     │  └─ verifyTextExtractionNotAlreadyInserted
│  │     ├─ cacmsEnableWatsonxExtractionAction
│  │     ├─ cacmsFindExistingEnhPermTextExtraction
│  │     └─ cacmsEnableEnhancedPermanentTextExtraction
│  └─ removeDynamicPackage
└─ (remove)
   └─ cacmsRemoveResources

Defined but never called:  verifySecrets (call commented in cacmsSetup),
                            graphQlGetPropertyDescriptionsSymName,
                            navigatorAdminConfig (stub "TBD")
```

---

## 4. Phase 0 – Start-up (l.1-137, 2631-2637)

| Step | Code | Detail |
|---|---|---|
| 0.1 | option parsing l.57 | `getopts c:k:f`: `_CFG`, `_CMD`, `_FORCE=true` (never used afterwards). |
| 0.2 | l.70 | `-c` empty → `usage()` (prints `usage: <me> -c path-of-config-file -k [install|remove]`), `exit 1`. |
| 0.3 | l.75 | `source "${_CFG}" 2>/dev/null 1>/dev/null` – all `CP4BA_INST_*` variables are loaded (errors silenced; a wrong path is not reported here). The properties file itself sources other relative files, so the **current directory must be the `scripts` folder**. |
| 0.4 | l.78-85 | Resolve symlinks of `BASH_SOURCE` → `_SCRIPT_PATH`, `_SCRIPT_DIR`. |
| 0.5 | l.88-94 | Require `$_SCRIPT_DIR/../../cp4ba-logger/scripts/logger.sh`; missing → print clone hint, `exit 1`; else `source` it (provides `log_info`, `log_warning`, `log_error`, `log_msg`). |
| 0.6 | l.95-115 | Defaults: `CP4BA_LOGGING_ENABLED=true`, `CP4BA_LOG_LEVEL=INFO`, `CP4BA_LOG_TO_CONSOLE=true`, `CP4BA_LOG_TO_FILE=false`, `CP4BA_LOG_FILE=""`, `CP4BA_LOG_MAX_SIZE=10 MiB`, `CP4BA_LOG_BACKUP_COUNT=5`. |
| 0.7 | l.2631 | Log banner + namespace. |

### 4.1 `setTemporaryFolder` (l.28)

- Default `_INST_TMP_FOLDER=/tmp`.
- If `CP4BA_INST_TMP_FOLDER` is set: must be an existing, readable and writable directory, otherwise coloured error and `exit 1`; on success `_INST_TMP_FOLDER` is overridden.
- Logs "Running with temporary folder …".
- Nested calls: none (only `log_info`).

### 4.2 `checkPrerequisites` (l.2595)

1. `CP4BA_INST_NAMESPACE` empty → error, `exit 1`.
2. `namespaceExist "<ns>"` → `oc get ns <ns> | grep <ns>`; result `0` (not found) → error, `exit 1`.
3. Loop (limit 60, `sleep 5`, ≈ 300 s): `resourceExist <ns> deployment <CR>-cpe-deploy` → `oc get deployment -n <ns> <name> | grep <name>`. As soon as the resource **exists** the function `return 0` (readiness is not checked). Limit reached → `_ERROR=1` → error "CPE deployment not found, cannot install CACMS without CPE", `exit 1`.
- Executed also for `-k remove`.

### 4.3 `getClusterDomain` (l.577)

- `oc get route -n <ns> cpd -o jsonpath={.spec.host}` → `cpd-<ns>.apps.<domain>`.
- `IFS="." read -r skipIt1 skipIt2 _CLUSTER_DOMAIN` → everything after the first two labels (`<domain>`), subsequent URLs are rebuilt as `cpd-<ns>.apps.<domain>`.
- Empty result → error, `exit 1`.

---

## 5. Phase 1 – Authentication and package preparation (install only)

### 5.1 `getAdminZenToken` (l.588)

| # | Action |
|---|---|
| 1 | `CONSOLE_HOST=https://<host of route platform-id-provider>`, `PAK_HOST=https://<host of route cpd>`. Empty → `exit 1`. |
| 2 | `curl -sk -X POST …/idprovider/v1/auth/identitytoken` with `grant_type=password&username=$CP4BA_INST_PAKBA_ADMIN_USER&password=$CP4BA_INST_PAKBA_ADMIN_PWD&scope=openid` → `jq -r .access_token` → `IAM_ACCESS_TK`. Empty → `exit 1`. |
| 3 | `curl -sk $PAK_HOST/v1/preauth/validateAuth -H "username:…" -H "iam-token: …"` → `jq -r .accessToken` → `ZEN_TK`. Empty → `exit 1`. |
- Nested calls: none. The token is **not refreshed**; long runs (text extraction phase) rely on token validity. `--THIS SECTION MUST BE UPDATED--` (token lifetime not documented in the analysed files).

### 5.2 `downloadOrVerifyPackage` (l.2554)

| # | Action |
|---|---|
| 1 | If `CP4BA_INST_CACMS_PACKAGE_DYNAMIC_DOWNLOAD_VER` is not empty: `_TMP_PCKG_FOLDER=${_INST_TMP_FOLDER}/CACMS-$RANDOM`, `cd` into it. |
| 2 | `curl -sk -LO https://github.com/ibm-ecm/ibm-content-assistant-client-managed-software/archive/refs/heads/<ver>.zip`. |
| 3 | File present → `unzip`, `_IS_DYNAMIC_PACKAGE=1`, `export CP4BA_INST_CACMS_PACKAGE_FOLDER=<tmp>/ibm-content-assistant-client-managed-software-<ver>`, delete zip. Absent → only `log_error "Download failed"`. |
| 4 | `cd` back. |
| 5 | `CP4BA_INST_CACMS_PACKAGE_FOLDER` must be an existing folder; otherwise error + warning ("Update variable CP4BA_INST_CACMS_PACKAGE_FOLDER or …DYNAMIC_DOWNLOAD_VER") and `exit 1`. |

---

## 6. Phase 2 – `cacmsSetup` (l.2541)

Sequence: `createGlobalCACert` → `createDefaultCACert` → `installCACMSOperator` → `createCACMSSecrets` → `waitOpenSearchClusterReady` → `sleep 5` → `createCACMSCluster` → `waitCACMSClusterReady`.

```mermaid
flowchart TD
    S["cacmsSetup"] --> G["createGlobalCACert"]
    G --> D["createDefaultCACert"]
    D --> O["installCACMSOperator"]
    O --> SE["createCACMSSecrets"]
    SE --> OS["waitOpenSearchClusterReady"]
    OS --> SL["sleep 5, give security job time"]
    SL --> CL["createCACMSCluster"]
    CL --> W["waitCACMSClusterReady"]

    G --> G1["cp4ba-create-certificates.sh -s cp4ba-global -l cp4ba-global"]
    G1 --> G2["oc create secret tls global-ca"]
    D --> D1["read IngressController default certificate"]
    D1 --> D2["oc create secret generic default-ca tls.crt"]
    O --> O1["createResourceFromFile x5"]
    O1 --> O2["updateNamespaceAndCreateResourceFromFile operator_group"]
    O2 --> O3["updateNamespaceAndCreateResourceFromFile subscription"]
    O3 --> O4["loop until operator pod Running"]
```

### 6.1 `createGlobalCACert` (l.504)

1. Skipped when `CP4BA_INST_SECRET_NAME_GLOBAL_CA` is empty.
2. `_CRT_TARGET_FOLDER=${_INST_TMP_FOLDER}/cert-<secret>-$USER-$RANDOM`, `mkdir -p`.
3. Executes **`../../cp4ba-installations/scripts/cp4ba-create-certificates.sh -c $_CFG -t <folder> -s cp4ba-global -l cp4ba-global`** (relative to the current directory; script content outside scope → `--THIS SECTION MUST BE UPDATED--`).
4. Exit 0 → `oc delete secret <global-ca>`, `oc create secret tls <global-ca> --cert=<folder>/ca.cert --key=<folder>/ca.key`, `rm -fr <folder>`.
5. Non-zero → `log_error`, `exit 1`.
- Not idempotent-safe: the secret is deleted and re-created at each run.

### 6.2 `createDefaultCACert` (l.525)

1. Skipped when `CP4BA_INST_SECRET_NAME_DEFAULT_CA` is empty.
2. `oc get ingresscontrollers.operator.openshift.io -n openshift-ingress-operator --no-headers | awk '{print $1}'` → controller name (all names, if more than one, are concatenated by `$(…)`).
3. `… -o jsonpath={.spec.defaultCertificate.name}` → certificate secret name.
4. `oc get secret <name> -n openshift-ingress` → decode `tls.key`, `tls.crt`.
5. Writes temp `.key`/`.crt` files, `oc delete secret <default-ca>`, `oc create secret generic <default-ca> --from-file=tls.crt=…` (only the certificate), removes temp files.
6. Missing controller, certificate name or key → `log_error` + `exit 1`.
- Defect: the test `! -z "_SEC_CRT"` (l.534) lacks `$`, so only the key emptiness is really verified.
- Defect: a cluster whose IngressController has **no** `spec.defaultCertificate` fails with "Cannot find ingress controller certificate name".

### 6.3 `installCACMSOperator` (l.786) and its nested helpers

| # | Action | Nested call / command |
|---|---|---|
| 1 | If `CP4BA_INST_CACMS_INSTALL_USAGE_METERING=true` → only `log_warning "Usage metering installation to be implemented"` | – |
| 2 | `CP4BA_INST_CACMS_PACKAGE_FOLDER` empty → `log_error`, `exit 1` (l.827-829) | – |
| 3 | Create CRD | `createResourceFromFile "cas_v1_cas_crd.yaml"` |
| 4 | Create ServiceAccount | `createResourceFromFile "service_account.yaml"` |
| 5 | Create Role | `createResourceFromFile "role.yaml"` |
| 6 | Create RoleBinding | `createResourceFromFile "role_binding.yaml"` |
| 7 | Create CatalogSource | `createResourceFromFile "catalogsource.yaml"` |
| 8 | Count OperatorGroups in the namespace; if 0 | `updateNamespaceAndCreateResourceFromFile "operator_group.yaml" <ns>` |
| 9 | Create Subscription | `updateNamespaceAndCreateResourceFromFile "subscription.yaml" <ns>` |
| 10 | Wait for operator | `while true`: `oc get pod -n <ns> | grep ibm-content-assistant-operator` → phase `Running`; **no sleep and no timeout** (busy loop of `oc` calls) |

`createResourceFromFile file [isMetering]` (l.729):
- With `isMetering=true`: look under `descriptors/usage-metering` (absent → warning, return 0).
- Otherwise: `find <package>/descriptors -name <file>`, excluding `usage-metering` when that sub-folder exists.
- File found → `log_info` + `oc create -f <file>` (output silenced; **failures such as AlreadyExists are invisible**); not found → `log_error "Cannot find file"` (script continues).

`updateNamespaceAndCreateResourceFromFile file ns [isMetering]` (l.757): same lookup, then `cat <file> | sed 's/REPLACE_NAMESPACE/<ns>/g' | oc apply -f -`.

### 6.4 `createCACMSSecrets` (l.618)

All secrets are deleted and re-created; each gets label `cas.ibm.com/backup-type=mandatory`.

| Secret | Content |
|---|---|
| `<OPENSEARCH_CLUSTER_NAME>-vector-db-creds` (= `my-opensearch-vector-db-creds`) | `VECTOR_DATABASE_USER_ID=genai-service-user`, `VECTOR_DATABASE_USER_PASSWORD=$CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_ADMIN_PASSWORD` |
| `ibm-content-assistant-secret` | `AI_PROVIDER_API_KEY_WATSONXPROD=$CP4BA_INST_CACMS_AIPROVIDER_API_KEY`, `AI_PROVIDER_SPACE_ID_WATSONXPROD=$CP4BA_INST_CACMS_AIPROVIDER_SPACE_ID` |
| `ibm-content-assistant-admin-key-secret` | `ACCESS_TOKEN_KEY_PASSPHRASE=$CP4BA_INST_CACMS_CAS_ADMIN_KEY_PASS_CERT`, file `admin_key.pem` (generated with `openssl genrsa -aes256 2048`, temp file `${_INST_TMP_FOLDER}/cp4ba-cacms-pem-$RANDOM`, removed afterwards) |

No nested script calls.

### 6.5 `waitOpenSearchClusterReady` (l.834) – four consecutive unbounded loops

1. `clusters.opensearch.cloudpackopen.ibm.com/<name>` `.status.phase == Available` (sleep 1).
2. At least 3 pods whose line contains `<name>` and `Running` (sleep 1).
3. `svc/<name>` exists (sleep 1).
4. Cluster `.status.conditions[type==Available].status == True` (sleep 1).
- If the OpenSearch cluster is never created the script **hangs forever** here. `--THIS SECTION MUST BE UPDATED--` (creation of the cluster is not part of this script).

### 6.6 `createCACMSCluster` (l.655)

1. `oc delete casclusters.cas.ibm.com <CAS_CR_NAME>`.
2. Default `CP4BA_INST_CACMS_CAS_SECRET_NAME=icp4a-root-ca` when empty.
3. `oc create -f -` of the `CASCluster` CR (heredoc, errors silenced): license accepted, pull secret `ibm-entitlement-key`, root CA, license type, platform, profile size, `sc_image_repository: cp.icr.io`, storage class `$CP4BA_INST_SC_FILE`, trusted certificates (`CAS_SECRET_NAME`, `OPENSEARCH_CUSTOM_CERT_SECRET_NAME`, `CCXAI_SECRET_NAME_GLOBAL_CA`, `CCXAI_SECRET_NAME_DEFAULT_CA`, `CCXAI_COS_BUCKET_URL_CERT_SECRET_NAME`, `CCXAI_IAM_URL_CERT_SECRET_NAME`), `vector_database` block (opensearch, BASICAUTH, SSL, URL `https://<cluster>.<ns>.svc.cluster.local:9200`).
4. Operator defaults are used for `content_assistant_configuration`.

### 6.7 `waitCACMSClusterReady` (l.709)

60 iterations × 1 s on `casclusters … .status.conditions[type==PostDeployCompleted].status == True`. After timeout the function simply returns; the caller logs "Content Assistant cluster is ready." regardless.

---

## 7. Phase 3 – `waitDeploymentsAndJobs` (l.1258) and wait helpers

```mermaid
flowchart TD
    W["waitDeploymentsAndJobs"] --> D1["_waitDeploymentReady cpe"]
    D1 --> D2["_waitDeploymentReady navigator"]
    D2 --> D3["_waitDeploymentReady graphql"]
    D3 --> D4["_waitDeploymentReady cmis"]
    D4 --> J1["poll every 5 s for job named like case-init-job"]
    J1 --> J2["_waitJobCompleted"]
    J2 --> E["log All required Deployments and Jobs ready"]

    subgraph H["_waitDeploymentReady name"]
      H1["loop: resourceExist deployment == found"] --> H2["loop: status.conditions not empty"]
      H2 --> H3["loop: condition Available == True"]
      H3 --> H4["loop: readyReplicas == replicas"]
    end
    D1 -.-> H1
```

| Helper | Lines | Behaviour |
|---|---|---|
| `_waitDeploymentReady name` | 1177 | 4 sequential unbounded loops (1 s): existence → conditions present → `Available=True` → `.status.readyReplicas == .status.replicas`. Always `return 1`. |
| `_restartDeployment name` | 1168 | Counts pods matching `name` (substring `grep`), then deletes **all pods whose name contains `name`** via `xargs oc delete pod`. Returns 0. |
| `_restartAndWaitDeployment name` | 1225 | `_restartDeployment` then `_waitDeploymentReady`. Race: right after the pod delete the old deployment may still report `Available=True` and all replicas ready, so the wait can return before the new pod is up. |
| `_waitJobCompleted name` | 1231 | Loop until `resourceExist job` is found, then loop until `.status.succeeded == 1`. |
| `waitDeploymentsAndJobs` | 1258 | Deployments `<CR>-cpe-deploy`, `-navigator-deploy`, `-graphql-deploy`, `-cmis-deploy`; then loops (5 s) to discover a job whose name contains `case-init-job`, then `_waitJobCompleted`. |

`--THIS SECTION MUST BE UPDATED--` `cmis` is not part of `sc_optional_components` in the recipe template; the CMIS wait would then never finish.

---

## 8. Phase 4 – `cacmsAIServiceSetup` (l.2519)

```mermaid
flowchart TD
    A["cacmsAIServiceSetup"] --> B["cacmsCreateProvidersConfigSecrets"]
    B --> C["cacmsDeployAIServices"]
    C --> D["waitAIServicesDeploymentReadiness, sleep 30"]
    D --> E["cacmsConfigureAIServicesSupportExtMCPClients"]
    E --> F["cacmsAIServicesSetupMetadataPluginDesktops"]
    F --> G["cacmsRestartCmisGraphqlDeployments"]
    G --> H["cacmsActivateContentAssistantGenAI"]
    H --> I["cacmsConfigureEnhPermTextExtraction"]
```

### 8.1 `cacmsCreateProvidersConfigSecrets` (l.1042)

- If any of `CP4BA_INST_CCXAI_API_KEY`, `_PRJ_ID`, `_MODEL_NAME`, `_PROVIDER_TEXT_EXTRACTION_URL` is empty → `log_error` (execution **continues**).
- `oc apply` Secret `ibm-providers-config-secret` (`providers_config.json`): `active_llm: watsonx_ai`; provider `watsonx`; `api_key`; `model`; `max_completion_tokens`; `temperature`; `url=$CP4BA_INST_GENAI_WX_URL_PROVIDER`; `deployment_mode`; `project_id`.

### 8.2 `cacmsDeployAIServices` (l.888)

1. `CP4BA_INST_SECRET_NAME_GLOBAL_CA` and `…_DEFAULT_CA` must be non-empty, else `exit 1`.
2. Nested: `resourceExist <ns> secret <global-ca>` (result `0` = missing → error), then the same for `<default-ca>`. Any missing → log "This secret is created by 'cp4ba-create-secrets.sh' in different repo…" and `exit 1`.
3. `oc delete ccxaiservices.ccxaiservices.operator.ibm.com ai-services`.
4. `oc apply -f -` of `CCXAIServices/ai-services` (see knowledge base §10.2). Relevant values: `sc_deployment_context: CP4A`, `root_ca_secret: icp4a-root-ca`, `trusted_certificate_list: [${CP4BA_INST_CCXAI_TRUSTED_CERT_LIST}]`, `sc_is_multiple_az: true`, `show_sensitive_logs: true`, core MCP and reasoning service 1 replica with debug logging; guided-search / legal-hold / redaction MCP servers commented out.
5. `--THIS SECTION MUST BE UPDATED--` the CCXAI operator (`ibm-ccx-ai-services-operator`) must already be running (not installed by this script).

### 8.3 `waitAIServicesDeploymentReadiness` (l.1008)

Warning "Not YET IMPLEMENTED", `sleep 30`, `return 0`. The AI Services pods are therefore **not** awaited, the following MCP step may run before they exist (the `oc patch` of the ConfigMap/CR can fail silently).

### 8.4 `cacmsConfigureAIServicesSupportExtMCPClients` (l.2417)

| # | Action |
|---|---|
| 1 | `OAUTH_ADMIN_SECRET` = decoded `OAUTH2_CLIENT_REGISTRATION_SECRET` from secret `platform-oidc-credentials`. |
| 2 | `CLIENT_ID=mcp-server-$(openssl rand -hex 8)`, `CLIENT_SECRET=$(openssl rand -base64 32)`, `MCP_URL=https://core-mcp-<ns>.apps.<domain>`. |
| 3 | `curl -X POST -u oauthadmin:<secret> -d {client registration JSON} $CPD_URL/oidc/endpoint/OP/registration` – scopes `openid profile email`, grants `authorization_code`/`refresh_token`, `redirect_uris: ["regexp:.*"]`, `allow_regexp_redirects: true`, `introspect_tokens: true`. **`$CPD_URL` is never assigned** → URL becomes `/oidc/endpoint/OP/registration` → `--THIS SECTION MUST BE UPDATED--`. Output is not checked. |
| 4 | Re-create secret `mcp-oauth-client-secret` (`client_id`, `client_secret`). |
| 5 | `oc patch configmap ibm-ai-services-integration-config --type=merge` → `data.oidc_client_secret=mcp-oauth-client-secret` (the ConfigMap is created by the CCXAI operator). |
| 6 | **Nested:** `cacmsCreateMcpConfigMap` → delete + `oc apply` ConfigMap `core-mcp-override-custom-configmap` with `AUTH_MODE=dual`, `OIDC_CONFIG_URL`, `OIDC_AUTHORIZATION_SERVER`, `OIDC_JWKS_URL`, `OIDC_ISSUER=KNOXSSO,https://127.0.0.1:443/idauth/oidc/endpoint/OP`, `OIDC_REQUIRED_SCOPES`, `MCP_SERVER_BASE_URL`, `IDP_CERT_PATH=""`. |
| 7 | `oc patch ccxaiservices ai-services --type=merge` → `core_mcp_server_configuration.custom_configmap=[{name: core-mcp-override-custom-configmap, is_env: true}]`. |
| 8 | `oc delete pod -l app.kubernetes.io/name=ibm-core-mcp-server-deploy`, then `oc wait --for=condition=ready … --timeout=300s` (output and failure ignored). |

### 8.5 `cacmsAIServicesSetupMetadataPluginDesktops` (l.2043)

Sequence: `cacmsCheckPackages` → `cacmsExtractPackages` → `cacmsAIServicesMetadataCopyToCPEPod` → `cacmsAIServicesPluginCopyToNAVPod` → `cacmsConfigureNavigator` → `cacmsRemovePackage`.

#### 8.5.1 `cacmsCheckPackages` (l.1083)

`exit 1` when any of these fails: `CP4BA_INST_CCXAI_INSTALL_PACKAGE_FULLPATH` file exists; if `…_FIX_FULLPATH` is set the fix file exists; `CP4BA_INST_CACMS_INSTALL_PACKAGE_FULLPATH` file exists; `CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH` is defined and can be created (`mkdir -p`). (The CACMS extract folder is **not** created here.)

#### 8.5.2 `cacmsExtractPackages` (l.1117)

1. Re-checks the two base package files (`exit 1` if absent).
2. `unzip -o <CCXAI package> -d <CCXAI extract folder>`.
3. Fix package: set and present → `unzip -o` into the same folder; empty → "No fix package defined"; set but missing → `exit 1`.
4. `unzip -o <CACMS package> -d <CACMS extract folder>` (same folder name as the CCXAI one in the properties file, so contents are merged).
- unzip output is silenced; extraction failures are not detected.

#### 8.5.3 `cacmsAIServicesMetadataCopyToCPEPod` (l.1296)

1. Locate first pod matching `<CR>-cpe-deploy-` (none → `log_error` + `exit 1`).
2. `oc cp <extract>/ccx-ai-services-metadata → <pod>:/tmp/`, `oc rsh … chmod +x /tmp/ccx-ai-services-metadata/ccx_ai_metadata.sh`.
3. Generate local `run-config.sh` (heredoc, `$(date)` expanded at generation time): `cd /tmp/ccx-ai-services-metadata`, `./ccx_ai_metadata.sh create CE_metadata.xml`, `./ccx_ai_metadata.sh insert MessageLoader.xml`; copy to the pod and `chmod +x`.
4. Backup `data/ECMPopulation.properties` → `.original`.
5. For each name in `CP4BA_INST_CCXAI_OBJECTSTORES` (CSV, `IFS=","`):
   - `sed` the original into the working file: WSI URL `http://127.0.0.1:9080/wsi/FNCEWS40MTOM`, `psi.UserName`, `psi.Password`, `psi.ObjectStoreName`, `psi.DomainName=P8DOMAIN`, `rs.CP.javascriptFile=/tmp/ccx-ai-services-metadata/data/RsChangePreprocessor.js`, `pop.ExistingStoragePolicyName=Default ASA Storage Policy`;
   - `oc cp` the file into the pod `data/` folder;
   - `oc rsh <pod> /tmp/ccx-ai-services-metadata/run-config.sh` (output discarded: **metadata errors are invisible**);
   - restore the original local file.
6. If `CP4BA_INST_CCXAI_INSTALL_PACKAGE_REMOVE_FROM_POD_AFTER_CONFIG=true` → remove `/tmp/ccx-ai-services-metadata` from the pod.
7. Remove local backup and `run-config.sh`.
- The admin password is substituted by `sed` and temporarily written to a file on the local disk and in the pod.

#### 8.5.4 `cacmsAIServicesPluginCopyToNAVPod` (l.1386)

1. Nested: `_waitDeploymentReady <CR>-navigator-deploy`.
2. Require `<extract>/genaiAgentPlugin.jar` and `<extract>/NavigatorFiles/genaiPlugin.jar` (else `exit 1`).
3. First pod `<CR>-navigator-deploy-*`; if found, `oc cp` both jars to `/opt/ibm/plugins/`. If no pod is found nothing happens (no error).

#### 8.5.5 `cacmsConfigureNavigator` (l.1777)

```mermaid
flowchart TD
    N["cacmsConfigureNavigator"] --> W1["_waitDeploymentReady navigator"]
    W1 --> S1["sleep 30"]
    S1 --> P1["configureGenAIAgentPlugin"]
    P1 --> P2["configureGenAIPlugin"]
    P2 --> D["cacmsConfigureNavDesktops"]
    D --> M["cacmsConfigureContentAssistantGuiArtifacts"]
    M --> A["cacmsAssociateMenusToDesktop"]
    A --> R["_restartAndWaitDeployment navigator"]
    R --> S2["sleep 30"]

    D --> D1["per desktop: GET desktop"]
    D1 --> D2["enable GenAIAgentPlugin if absent"]
    D2 --> L1["updateDesktopLayoutForGenaiAgentRepositorySearch"]
    L1 --> D3["GET desktop again"]
    D3 --> D4["enable GenAIPlugin if absent"]
    D4 --> L2["updateDesktopLayoutForGenaiAgentRepositorySearch"]
```

**`configureGenAIAgentPlugin url`** (l.1420) / **`configureGenAIPlugin url`** (l.1461)
- `POST https://cpd-<ns>.apps.<domain>/icn/navigator/admin/v1/plugins` with body `{id, pluginJar{filePath, validateChecksum:false}, orderIndex:1, configuration}`:
  - `GenAIAgentPlugin`: `/opt/ibm/plugins/genaiAgentPlugin.jar`, configuration `{"serverUrl":"https://cpd-<ns>.apps.<domain>/reasoningservice/"}`;
  - `GenAIPlugin`: `/opt/ibm/plugins/genaiPlugin.jar`, configuration `{"desktopSuggestions":[]}`.
- Response analysis: contains `"status":409` → warning "already installed"; contains `"status"` → error; else reads `.plugin.id/.name/.version` and logs success, or "Unknown error".

**`cacmsConfigureNavDesktops`** (l.1909) – for each desktop in `CP4BA_INST_CCXAI_NAVIGATOR_DESKTOPS`:
1. `GET /icn/navigator/admin/v1/desktops/<id>`; `code`/`status` present → warning "Desktop not found".
2. If `.desktop.generalConfig.pluginOptions.enabledPluginIds` lacks `GenAIAgentPlugin`: `PUT` the same endpoint with `generalConfig.pluginOptions` (existing options + the new id, `enableAllPlugins=false`). Else warning "already enabled".
3. Nested: `updateDesktopLayoutForGenaiAgentRepositorySearch <desktop>`.
4. `GET` again; same procedure for `GenAIPlugin`.
5. Nested again: `updateDesktopLayoutForGenaiAgentRepositorySearch <desktop>` (so the layout function runs twice per desktop).
- Defect: after each `PUT` the error test reads `_ERR_CODE` (from the previous GET) and `_ERR_STATUS` of the PUT, so a failing PUT with `message` only is not always reported.
- `enableAllPlugins=false` restricts the desktop to the listed plugins (side effect on desktops that relied on "all plugins").

**`updateDesktopLayoutForGenaiAgentRepositorySearch desktop`** (l.1807) – two independent blocks, each: GET desktop → check feature in `.desktop.layoutConfig.features[]` → if absent append `{id, repositoryIds:[<defaultRepositoryId>], defaultRepositoryId}` → normalise enum strings with `sed` (`EXPANDED_ON_SELECT→expandedOnSelect`, `DETAILS→details`, `MAGAZINE→magazine`, `FILMSTRIP→filmstrip`) → `PUT {"layoutConfig": …}`:
- block 1 → feature `genaiAgentRepositorySearch`;
- block 2 → feature `genaiRepositorySearch`.
- The code comment `# ??? verify original repositoryIds` and `# to be optimized` indicate open points.

**`cacmsConfigureContentAssistantGuiArtifacts`** (l.1507)
1. `POST …/icn/navigator/jaxrs/logon` (`desktop=admin`, header `auth-token-realm: InternalIamRealm`, cookie jar `${_INST_TMP_FOLDER}/icn-cookie-$USER-$RANDOM.cks`); response prefix (first 4 chars, anti-JSON-hijacking `{}&&`) stripped; `security_token` extracted.
2. Four `POST …/jaxrs/admin/configuration?action=multiple&…&configuration=MenuConfig…` calls adding menu configurations and appending them to `ApplicationConfig/navigator` `menus`:

| Menu id | Type | Items |
|---|---|---|
| `GenAICompareContentListToolbar` | `ContentListToolbar` | RefreshGrid, Import, CreateFolder, DefaultNew, Separator, CompareAction |
| `GenAICompareSearchResultsToolbar` | `SearchResultsToolbar` | RefreshGrid, Import, ODImport, CreateFolder, DefaultNew, Separator, ExportAll, CompareAction |
| `GenAIItemContextMenu` | `ItemContextMenu` | standard document actions (View, Preview, ViewVersionsAction, MergeSplit, ViewFullReport, Edit, … DefaultHolds) |
| `GenAIFavoriteItemContextMenu` | `FavoriteItemContextMenu` | standard favourite actions (… RenameFavorite, DeleteFavorite …) |

3. Each response (minus the 4-char prefix) is checked for `.errors`; errors are logged and execution continues. Cookie file removed at the end.

**`cacmsAssociateMenusToDesktop`** (l.1724): new logon as above; for each desktop `POST …/jaxrs/admin/configuration?action=update&configuration=DesktopConfig&id=<desktop>` with `ContentListToolbar`, `SearchResultsToolbar`, `ItemContextMenu`, `FavoriteItemContextMenu` mapped to the four GenAI menus; errors logged.

Then `_restartAndWaitDeployment <CR>-navigator-deploy` (nested `_restartDeployment` + `_waitDeploymentReady`) and `sleep 30`.

#### 8.5.6 `cacmsRemovePackage` (l.1151)

`rm -fr` of the CCXAI extract folder and then of the CACMS extract folder (when set and existing). With identical folder names the second branch finds nothing.

### 8.6 `cacmsRestartCmisGraphqlDeployments` (l.2506)

`_waitDeploymentReady cpe` → `sleep 15` → `_restartAndWaitDeployment cmis` → `sleep 30` → `_restartAndWaitDeployment graphql` → `sleep 60` → `_waitDeploymentReady navigator`.
Purpose: make the new metadata (added in the CPE) visible to CMIS and GraphQL.

### 8.7 `cacmsActivateContentAssistantGenAI` (l.2067)

```mermaid
flowchart TD
    A["for each object store in CP4BA_INST_CCXAI_OBJECTSTORES"] --> B["graphQlGetObjectStoreIdByName"]
    B --> C{"id found?"}
    C -- no --> C1["log_error, next store"]
    C -- yes --> D["graphQlEnableGenAI name id"]
    D --> D1["graphQlIsGenAIEnabled"]
    D1 --> E{"embedding model already set?"}
    E -- yes --> E1["log existing values, return 0"]
    E -- no --> E2["mutation changeObject GenaiConfiguration"]
    E1 --> F{"return code 0?"}
    E2 --> F
    F -- no --> A
    F -- yes --> G["graphQlQueryDocumentClass id Document"]
    G --> H{"class id found?"}
    H -- no --> H1["log_error subscriptions skipped"]
    H -- yes --> I["graphQlEnableVectorIndexingSubs"]
    I --> J["graphQlEnableSummarizationSubs"]
```

| Function | Lines | GraphQL operation | Result handling |
|---|---|---|---|
| `graphQlGetObjectStoreIdByName name` | 141 | `query objectStore(identifier:name){id}` | echoes id (empty on errors) |
| `graphQlEnableGenAI name id` | 253 | nested `graphQlIsGenAIEnabled`; if not configured: `mutation changeObject` on `GenaiConfiguration` `{E062708C-0000-C817-9209-7AA8350812CF}` with `GenaiAccessCode=ClientManaged`, `GenaiServiceUrl=https://content-assistant-svc.<ns>.svc.cluster.local:9443`, `GenaiLLMDefaultModel=$CP4BA_INST_CCXAI_MODEL_NAME`, `GenaiEmbeddingModelName=$CP4BA_INST_CCXAI_MODEL_EMBEDDING_NAME`, three `GenaiPreferred*ExtractFormat=markdown`, `actions:[{type:UPDATE}]` | missing args → return 1; already set → warnings listing the 7 values, return 0; mutation error → return 1 |
| `graphQlIsGenAIEnabled name` | 191 | `query object(repositoryIdentifier:name, classIdentifier:GenaiConfiguration, identifier:{E062708C-…})` reading the 7 `Genai*` properties; stores the response in `_GENAI_PROPERTIES` | returns 1 when `GenaiEmbeddingModelName` has a value; GraphQL errors are logged and treated as "not configured" |
| `graphQlQueryDocumentClass id className` | 165 | `query classDescription(repositoryIdentifier:id, identifier:className){displayName, descriptiveText, name, id, immediateSubclassDescriptions}` | echoes the raw response; caller extracts `.data.classDescription.id` |
| `graphQlEnableVectorIndexingSubs name id classId className` | 368 | `mutation changeObject` CREATE `ClassSubscription` "Document Vector Index": `EventAction {9F3DD4AF-2186-40DF-8AAE-55B9B65BDDF1}`, `SubscriptionTarget` = Document class, `SubscribedEvents` = `UpdateEvent`, `CheckinEvent`; `IsEnabled`, `IsSynchronous`, `IncludeSubclassesRequested` = true | error → log + return 1 (caller ignores) |
| `graphQlEnableSummarizationSubs …` | 436 | same with `DisplayName` "Document Summary" and `EventAction {C3A08824-B416-49D7-815A-00715B12E4C2}` | same |

**Behaviour to know:** `graphQlEnableGenAI` returns `0` both when it *updated* the configuration and when it *skipped* because values already existed, so on a re-run the two subscriptions are **created again** (the mutation uses `CREATE`, with no existence check) → duplicate `ClassSubscription` objects.

### 8.8 `cacmsConfigureEnhPermTextExtraction` (l.2371)

```mermaid
flowchart TD
    A["for each object store"] --> B["graphQlGetObjectStoreIdByName"]
    B --> C{"id found?"}
    C -- no --> C1["log_error, next"]
    C -- yes --> D["cacmsEnablePermanentTextExtraction id name Document"]
    D --> D1["verifyTextExtractionNotAlreadyInserted"]
    D1 --> D2{"TIPD already present?"}
    D2 -- yes --> D3["warning, return 0"]
    D2 -- no --> D4["mutation admUpdateClassDefinition insert TIPD Persistent Text Extract"]
    D3 --> E["cacmsEnableWatsonxExtractionAction id name"]
    D4 --> E
    E --> F{"return 0?"}
    F -- no --> F1["_ERR=1"]
    F -- yes --> G["cacmsFindExistingEnhPermTextExtraction id"]
    G --> H{"list empty?"}
    H -- yes --> I["cacmsEnableEnhancedPermanentTextExtraction id name Document"]
    H -- no --> J["nothing to do"]
    I --> K{"return 1?"}
    K -- yes --> F1
```

| Function | Lines | Operation |
|---|---|---|
| `cacmsEnablePermanentTextExtraction id name class` | 2306 | Calls `verifyTextExtractionNotAlreadyInserted` (query `admClassDefinition … TextIndexingPreprocessorDefinitions`; returns 1 when the first entry has a display name). If absent: `mutation admUpdateClassDefinition` on class **`Document` (hard-coded; the `class` argument is ignored)** inserting a dependent object `DisplayName "TIPD Persistent Text Extract"`, `TextIndexingPreprocessorAction {B83DD197-BC50-C401-87B5-8C63B9A00000}`. Error → logs `serverErrorMessage`, return 1 (the caller does **not** test the result). |
| `cacmsEnableWatsonxExtractionAction id name` | 2188 | Hex-encodes the watsonx API key (`echo -n … | od -An -t x1 | tr -d ' \n'`), then `mutation changeObject` UPDATE of `TxeWatsonxExtractionAction` `{2ABF31AC-E82A-4BF6-92DE-01C1D31C4476}`: `IsEnabled=true`, `TxeICOSApiKey` (= hex key), `TxeICOSConnectionGuid=$CP4BA_INST_CCXAI_COS_BUCKET_CONN_ID`, `TxeICOSUrl=$CP4BA_INST_CCXAI_COS_BUCKET_URL`, `TxeWatsonDesiredMetadataTypes=[kvps,tables,markdown]`, `TxeWatsonOcrMode=enabled`, `TxeWatsonServiceUrl=$CP4BA_INST_CCXAI_PROVIDER_TEXT_EXTRACTION_URL`, `TxeWatsonxApiKey` (= hex key), `TxeWatsonxSpaceGuid=$CP4BA_INST_CCXAI_SPACE_ID`. Returns 0/1. The ICOS API key is set equal to the watsonx API key. |
| `cacmsFindExistingEnhPermTextExtraction id` | 2107 | `query repositoryObjects(from:"TxeEnhancedExtractionSettings"){independentObjects{…}}`; echoes the JSON array (global `_INDIP_OBJECTS`). |
| `cacmsEnableEnhancedPermanentTextExtraction id name class` | 2134 | `mutation changeObject` CREATE `TxeEnhancedExtractionSettings` `DisplayName "Enhanced Extraction Settings"`, `TxeExtractionClass` = class. Returns 0/1. |

The function sets `_ERR=1` on Watsonx-action or Enhanced-settings failure, logs a final error and returns `_ERR`; the main program ignores the return value and continues to `removeDynamicPackage` and `exit 0`.

---

## 9. Phase 5 – Clean-up

`removeDynamicPackage` (l.2585): when `_IS_DYNAMIC_PACKAGE=1` and the temporary folder exists → `rm -fr ${_TMP_PCKG_FOLDER}`. Then `exit 0`.

---

## 10. `-k remove` path

`checkPrerequisites` → `getClusterDomain` → `cacmsRemoveResources` (l.878):

```
oc delete casclusters.cas.ibm.com <CAS_CR_NAME>
oc delete secret <cluster>-vector-db-creds
oc delete secret ibm-content-assistant-secret
oc delete secret ibm-content-assistant-admin-key-secret
oc delete secret ibm-content-assistant-api-keys-secret
```

Not removed: operator subscription/CRD/catalog, `global-ca`, `default-ca`, `CCXAIServices ai-services`, providers/MCP secrets and ConfigMaps, Navigator plugins/menus/desktop changes, `GenaiConfiguration`, class subscriptions, text-extraction settings, metadata loaded into the object stores.

---

## 11. Sequence of external interactions

```mermaid
sequenceDiagram
    autonumber
    participant S as cp4ba-content-assistant.sh
    participant OC as OpenShift API (oc)
    participant GH as GitHub
    participant ZEN as CPFS IAM and Zen
    participant CPE as CPE pod and GraphQL
    participant ICN as Navigator pod and REST
    participant CAS as CASCluster casdeploy
    participant AIS as CCXAIServices ai-services

    S->>OC: checkPrerequisites: ns, CPE deployment
    S->>OC: getClusterDomain: route cpd
    S->>ZEN: identity token, validateAuth (Zen token)
    S->>GH: download CACMS package zip
    S->>OC: global-ca and default-ca secrets
    S->>OC: CRD, SA, Role, RoleBinding, CatalogSource, OperatorGroup, Subscription
    OC-->>S: operator pod Running
    S->>OC: vector-db-creds, content-assistant-secret, admin-key-secret
    S->>OC: wait OpenSearch cluster
    S->>OC: create CASCluster
    OC->>CAS: operator reconcile
    S->>OC: wait cpe, navigator, graphql, cmis deployments and case-init-job
    S->>OC: ibm-providers-config-secret, CCXAIServices
    OC->>AIS: operator reconcile
    S->>ZEN: register OAuth client for MCP
    S->>OC: mcp secret, ConfigMaps, patch ai-services, restart MCP pod
    S->>CPE: oc cp metadata, run ccx_ai_metadata.sh per object store
    S->>ICN: oc cp plugin jars
    S->>ICN: REST: plugins, desktops, layouts, menus
    S->>OC: restart navigator
    S->>OC: restart cmis and graphql
    S->>CPE: GraphQL GenaiConfiguration, 2 subscriptions per store
    S->>CPE: GraphQL text extraction, watsonx action, enhanced settings
```

---

## 12. Time budget and waiting behaviour

| Where | Wait | Bounded |
|---|---|---|
| `checkPrerequisites` | up to 60 × 5 s | yes (300 s) |
| `installCACMSOperator` operator pod | busy loop | **no** |
| `waitOpenSearchClusterReady` | 4 loops × 1 s | **no** |
| `cacmsSetup` | `sleep 5` | fixed |
| `waitCACMSClusterReady` | 60 × 1 s | yes, silent |
| `waitDeploymentsAndJobs` / `_waitDeploymentReady` / `_waitJobCompleted` | 1 s (5 s for job discovery) | **no** |
| `waitAIServicesDeploymentReadiness` | `sleep 30` | fixed |
| MCP pod `oc wait` | 300 s | yes, result ignored |
| `cacmsConfigureNavigator` | `sleep 30` before and after | fixed |
| `cacmsRestartCmisGraphqlDeployments` | 15 + 30 + 60 s | fixed |

---

## 13. Resources created or modified

| Kind / target | Name | Function |
|---|---|---|
| Secret TLS | `global-ca` | `createGlobalCACert` |
| Secret Opaque | `default-ca` | `createDefaultCACert` |
| CRD, SA, Role, RoleBinding, CatalogSource, OperatorGroup (if none), Subscription | from package descriptors | `installCACMSOperator` |
| Secret | `<cluster>-vector-db-creds`, `ibm-content-assistant-secret`, `ibm-content-assistant-admin-key-secret` | `createCACMSSecrets` |
| CASCluster | `<CAS_CR_NAME>` (`casdeploy`) | `createCACMSCluster` |
| Secret | `ibm-providers-config-secret` | `cacmsCreateProvidersConfigSecrets` |
| CCXAIServices | `ai-services` (created, later patched) | `cacmsDeployAIServices`, `cacmsConfigureAIServicesSupportExtMCPClients` |
| Secret | `mcp-oauth-client-secret` | `cacmsConfigureAIServicesSupportExtMCPClients` |
| ConfigMap | `ibm-ai-services-integration-config` (patched), `core-mcp-override-custom-configmap` | same + `cacmsCreateMcpConfigMap` |
| Zen OIDC client | `mcp-server-<hex>` | `cacmsConfigureAIServicesSupportExtMCPClients` |
| CPE pod files | `/tmp/ccx-ai-services-metadata`, `/tmp/run-config.log` | `cacmsAIServicesMetadataCopyToCPEPod` |
| CPE metadata | per object store (`CE_metadata.xml`, `MessageLoader.xml`) | same |
| Navigator pod files | `/opt/ibm/plugins/genaiAgentPlugin.jar`, `genaiPlugin.jar` | `cacmsAIServicesPluginCopyToNAVPod` |
| Navigator config | plugins `GenAIAgentPlugin`, `GenAIPlugin`; menus (4); desktop plugin lists, layout features, menu bindings | `cacmsConfigureNavigator` and callees |
| CPE objects | `GenaiConfiguration`, 2 `ClassSubscription`, `TextIndexingPreprocessorDefinitions` entry, `TxeWatsonxExtractionAction`, `TxeEnhancedExtractionSettings` | Phases 8.7, 8.8 |
| Pod restarts | navigator (in `cacmsConfigureNavigator`), cmis, graphql (in `cacmsRestartCmisGraphqlDeployments`), MCP pod | helpers |

---

## 14. Defects and open points found while tracing the calls

1. `--THIS SECTION MUST BE UPDATED--` `$CPD_URL` is never defined (§8.4 step 3).
2. Re-run creates **duplicate** vector-index and summary `ClassSubscription` objects (§8.7); the script is only partially idempotent.
3. `_waitDeploymentReady`/`_restartAndWaitDeployment` race after pod deletion (§7).
4. `createDefaultCACert`: `! -z "_SEC_CRT"` missing `$`.
5. `cacmsEnablePermanentTextExtraction` ignores its class argument and its failure is not propagated.
6. `verifyTextExtractionNotAlreadyInserted` returns "already inserted" as soon as the first entry has a display name, whichever it is; its second test `! -z "_TIPA"` also lacks `$`.
7. Error tests after `PUT` in `cacmsConfigureNavDesktops` and `updateDesktopLayout…` use `_ERR_CODE` of the preceding GET.
8. `waitAIServicesDeploymentReadiness` is a stub, so MCP configuration may start before the CCXAI operator has created the ConfigMap and pods.
9. Unbounded loops (operator pod without `sleep`, OpenSearch, deployments, job) can hang indefinitely.
10. Almost all `oc`/`curl` output is discarded (`2>/dev/null 1>/dev/null`), so most failures are only visible by their consequences; the script always ends with `exit 0` after the `install` branch.
11. `-f` is parsed but unused; `verifySecrets`, `graphQlGetPropertyDescriptionsSymName`, `navigatorAdminConfig` are dead code.
12. Both package zips use the same extract folder name in the properties file (merged content), and the CACMS extract folder is not created by `cacmsCheckPackages`.
13. `--THIS SECTION MUST BE UPDATED--` creation of the OpenSearch cluster, of the CCXAI operator, of secrets `my-iam-tls` / `my-ccxai-cos-bucket-tls` and of the certificate script's behaviour are outside this script.
