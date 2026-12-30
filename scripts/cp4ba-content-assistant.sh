#!/bin/bash

#set -euo pipefail

_me=$(basename "$0")

_CFG=""
_CMD=""
_FORCE=false
_PREREQ_CHECK_ONLY=false
_IS_DYNAMIC_PACKAGE=0
_TMP_PCKG_FOLDER=""
_CLUSTER_DOMAIN=""

IAM_ACCESS_TK=""
ZEN_TK=""

_INDIP_OBJECTS=""

#--------------------------------------------------------
_CLR_RED="\033[0;31m"   #'0;31' is Red's ANSI color code
_CLR_GREEN="\033[0;32m"   #'0;32' is Green's ANSI color code
_CLR_YELLOW="\033[1;33m"   #'1;32' is Yellow's ANSI color code
_CLR_BLUE="\033[0;34m"   #'0;34' is Blue's ANSI color code
_CLR_NC="\033[0m"

#--------------------------------------------------------
_INST_TMP_FOLDER="/tmp"
setTemporaryFolder () {
  _OK=0
  _ERR_MSG_FOLDER="is a folder"
  _ERR_MSG_PERMISSIONS=""
  if [[ ! -z "${CP4BA_INST_TMP_FOLDER}" ]]; then
    if [[ -d "${CP4BA_INST_TMP_FOLDER}" ]]; then
      if [[ -r "${CP4BA_INST_TMP_FOLDER}" ]] && [[ -w "${CP4BA_INST_TMP_FOLDER}" ]]; then 
        _OK=1
      else
        _ERR_MSG_PERMISSIONS=", you have not rights to read and/or write"
        _OK=-1
      fi
    else
      _ERR_MSG_FOLDER="is NOT a folder"
    fi

    if [[ $_OK -lt 1 ]]; then
      echo -e "${_CLR_RED}[✗] ERROR '${_CLR_YELLOW}${CP4BA_INST_TMP_FOLDER}${_CLR_RED}' is not a valid temporary folder, check if it is a folder or if you have write permissions !${_CLR_NC}"
      echo -e "${_CLR_RED} '${_CLR_YELLOW}${CP4BA_INST_TMP_FOLDER}${_CLR_RED}' ${_ERR_MSG_FOLDER}${_ERR_MSG_PERMISSIONS}${_CLR_NC}"
      exit 1
    fi
    export _INST_TMP_FOLDER="${CP4BA_INST_TMP_FOLDER}"
  fi
  log_info "${_CLR_GREEN}Running with temporary folder '${_CLR_YELLOW}${_INST_TMP_FOLDER}${_CLR_GREEN}'${_CLR_NC}"

}

#--------------------------------------------------------
# read command line params
while getopts c:k:fy flag
do
    case "${flag}" in
        c) _CFG=${OPTARG};;
        k) _CMD=${OPTARG};;
        f) _FORCE=true;;
        y) _PREREQ_CHECK_ONLY=true;;
    esac
done

usage() {
  echo "usage: $_me -c path-of-config-file -k [install|remove]"
}

if [[ -z "${_CFG}" ]]; then
  usage 
  exit 1
fi

source "${_CFG}" 2>/dev/null 1>/dev/null

#----------------------------------------------------
_SCRIPT_PATH="${BASH_SOURCE}"
while [ -L "${_SCRIPT_PATH}" ]; do
  _SCRIPT_DIR="$(cd -P "$(dirname "${_SCRIPT_PATH}")" >/dev/null 2>&1 && pwd)"
  _SCRIPT_PATH="$(readlink "${_SCRIPT_PATH}")"
  [[ ${_SCRIPT_PATH} != /* ]] && _SCRIPT_PATH="${_SCRIPT_DIR}/${_SCRIPT_PATH}"
done
_SCRIPT_PATH="$(readlink -f "${_SCRIPT_PATH}")"
_SCRIPT_DIR="$(cd -P "$(dirname -- "${_SCRIPT_PATH}")" >/dev/null 2>&1 && pwd)"

#----------------------------------------------------
if [[ ! -f "$_SCRIPT_DIR/../../cp4ba-logger/scripts/logger.sh" ]]; then
  echo "Error, log package not found !"
  echo "Clone it alongside with other cp4ba-..."
  echo "use the command: git clone https://github.com/marcoantonioni/cp4ba-logger"
  exit 1
fi
source $_SCRIPT_DIR/../../cp4ba-logger/scripts/logger.sh
if [[ -z "${CP4BA_LOGGING_ENABLED}" ]]; then 
  export CP4BA_LOGGING_ENABLED=true
fi
if [[ -z "${CP4BA_LOG_LEVEL}" ]]; then 
  export CP4BA_LOG_LEVEL="INFO"
fi
if [[ -z "${CP4BA_LOG_TO_CONSOLE}" ]]; then 
  export CP4BA_LOG_TO_CONSOLE=true
fi
if [[ -z "${CP4BA_LOG_TO_FILE}" ]]; then 
  export CP4BA_LOG_TO_FILE=false
fi
if [[ -z "${CP4BA_LOG_FILE}" ]]; then 
  export CP4BA_LOG_FILE=""
fi
if [[ -z "${CP4BA_LOG_MAX_SIZE}" ]]; then 
  export CP4BA_LOG_MAX_SIZE=$((10 * 1024 * 1024))
fi
if [[ -z "${CP4BA_LOG_BACKUP_COUNT}" ]]; then 
  export CP4BA_LOG_BACKUP_COUNT=5
fi

#-------------------------------
resourceExist () {
#    echo "namespace name: $1"
#    echo "resource type: $2"
#    echo "resource name: $3"
  if [ $(oc get $2 -n $1 $3 2>/dev/null | grep $3 2>/dev/null | wc -l) -lt 1 ];
  then
      return 0
  fi
  return 1
}

#-------------------------------
namespaceExist () {
# ns name: $1
  if [ $(oc get ns $1 2>/dev/null | grep $1 2>/dev/null | wc -l 2>/dev/null ) -lt 1 ];
  then
      return 0
  fi
  return 1
}


#------------------------------------------------------
graphQlGetObjectStoreIdByName() {
  _OS_NAME=$1
  _OS_ID=""
  _DATA='{
    "query": "{
      objectStore(identifier: \"'${_OS_NAME}'\") {
        id
      }
    }"
  }'
  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" \
                -H 'Accept: application/json' \
                -H 'Content-Type: application/json' \
                -d "$_DATA" -X POST "${url}")
  _ERRORS=$(echo $RESPONSE | jq .errors)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then
    _OS_ID=$(echo $RESPONSE | jq .data.objectStore.id | sed 's/"//g')
  fi

  echo $_OS_ID
}

#------------------------------------------------------
graphQlQueryDocumentClass() {
  _OS_ID=$1
  _CLASS_NAME=$2
  _DATA='{
    "query": "{
      classDescription (repositoryIdentifier: \"'${_OS_ID}'\" identifier: \"'${_CLASS_NAME}'\") {
        displayName,
        descriptiveText,
        name,
        id,
        immediateSubclassDescriptions {
          id,
          displayName
        }
      }
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")
  echo $RESPONSE
}

#------------------------------------------------------
_GENAI_PROPERTIES=""
graphQlIsGenAIEnabled() {
  # https://www.ibm.com/docs/en/content-cortex/26.0.1?topic=extensions-genai

  _OS_NAME=$1

  if [[ -z "${_OS_NAME}" || -z "${_OS_ID}" ]]; then
    log_error "Missing values for objectore, name '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}' id '${_CLR_YELLOW}${_OS_ID}${_CLR_GREEN}'"
    return 0
  fi

  _DATA='{
    "query": "{
      object(
        repositoryIdentifier: \"'${_OS_NAME}'\"
        classIdentifier: \"GenaiConfiguration\"
        identifier: \"{E062708C-0000-C817-9209-7AA8350812CF}\"
      ) {
        className
        ... on IndependentlyPersistableObject {
          updateSequenceNumber
        }
        properties(
          includes: [
            \"GenaiAccessCode\"
            \"GenaiServiceUrl\"
            \"GenaiLLMDefaultModel\"
            \"GenaiEmbeddingModelName\"
            \"GenaiPreferredIndexingExtractFormat\"
            \"GenaiPreferredInferenceExtractFormat\"
            \"GenaiPreferredSummaryExtractFormat\"
          ]
        ) {
          alias
          value
        }
      }
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")

  _ERRORS=$(echo $RESPONSE | jq .errors)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then
    _GENAI_PROPERTIES="$RESPONSE"
    _EMBEDDING_MODEL=$(echo "${_GENAI_PROPERTIES}" | jq '.data.object.properties[] | select(.alias == "GenaiEmbeddingModelName")')
    if [[ ! -z "${_EMBEDDING_MODEL}" ]]; then
      _VALUE=$(echo "${_EMBEDDING_MODEL}" | jq .value | sed 's/"//g' | sed 's/null//g')
      if [[ ! -z "${_VALUE}" ]]; then
        return 1
      fi
    fi
  else
    _ERR_MSG=$(echo ${_ERRORS} | jq .[0].extensions.serverErrorMessage | sed 's/"//g')
    log_error "Cannot read GenaiConfiguration"
    log_error "  ERROR: ${_ERR_MSG}"
  fi
  return 0
}

#------------------------------------------------------
graphQlEnableGenAI() {
  # https://www.ibm.com/docs/en/content-cortex/26.0.1?topic=extensions-genai

  _OS_NAME=$1
  _OS_ID=$2

  if [[ -z "${_OS_NAME}" || -z "${_OS_ID}" ]]; then
    log_error "Missing values for objectore, name '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}' id '${_CLR_YELLOW}${_OS_ID}${_CLR_GREEN}'"
    return 1
  fi

  graphQlIsGenAIEnabled "${_OS_NAME}"
  if [[ $? -eq 1 ]]; then
    log_warning "Cannot update GenaiConfiguration, values already set for objectstore '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}'"
    _ACCESS_CODE=$(echo "${_GENAI_PROPERTIES}" | jq '.data.object.properties[] | select(.alias == "GenaiAccessCode")')
    _SRV_URL=$(echo "${_GENAI_PROPERTIES}" | jq '.data.object.properties[] | select(.alias == "GenaiServiceUrl")')
    _DEFAULT_MODEL=$(echo "${_GENAI_PROPERTIES}" | jq '.data.object.properties[] | select(.alias == "GenaiLLMDefaultModel")')
    _EMBEDDING_MODEL=$(echo "${_GENAI_PROPERTIES}" | jq '.data.object.properties[] | select(.alias == "GenaiEmbeddingModelName")')
    _PREF_IDX_FORMAT=$(echo "${_GENAI_PROPERTIES}" | jq '.data.object.properties[] | select(.alias == "GenaiPreferredIndexingExtractFormat")')
    _PREF_INFER_FORMAT=$(echo "${_GENAI_PROPERTIES}" | jq '.data.object.properties[] | select(.alias == "GenaiPreferredInferenceExtractFormat")')
    _PREF_SUMM_FORMAT=$(echo "${_GENAI_PROPERTIES}" | jq '.data.object.properties[] | select(.alias == "GenaiPreferredSummaryExtractFormat")')

    _ACCESS_CODE=$(echo "${_ACCESS_CODE}" | jq .value | sed 's/"//g' | sed 's/null//g')
    _SRV_URL=$(echo "${_SRV_URL}" | jq .value | sed 's/"//g' | sed 's/null//g')
    _DEFAULT_MODEL=$(echo "${_DEFAULT_MODEL}" | jq .value | sed 's/"//g' | sed 's/null//g')
    _EMBEDDING_MODEL=$(echo "${_EMBEDDING_MODEL}" | jq .value | sed 's/"//g' | sed 's/null//g')
    _PREF_IDX_FORMAT=$(echo "${_PREF_IDX_FORMAT}" | jq .value | sed 's/"//g' | sed 's/null//g')
    _PREF_INFER_FORMAT=$(echo "${_PREF_INFER_FORMAT}" | jq .value | sed 's/"//g' | sed 's/null//g')
    _PREF_SUMM_FORMAT=$(echo "${_PREF_SUMM_FORMAT}" | jq .value | sed 's/"//g' | sed 's/null//g')
    
    log_warning "  GenaiAccessCode: ${_ACCESS_CODE}"
    log_warning "  GenaiServiceUrl: ${_SRV_URL}"
    log_warning "  GenaiLLMDefaultModel: ${_DEFAULT_MODEL}"
    log_warning "  GenaiEmbeddingModelName: ${_EMBEDDING_MODEL}"
    log_warning "  GenaiPreferredIndexingExtractFormat: ${_PREF_IDX_FORMAT}"
    log_warning "  GenaiPreferredInferenceExtractFormat: ${_PREF_INFER_FORMAT}"
    log_warning "  GenaiPreferredSummaryExtractFormat: ${_PREF_SUMM_FORMAT}"

    return 0
  fi

  # create
  _DATA='{
    "query": "mutation {
      changeObject(
        repositoryIdentifier: \"'${_OS_ID}'\"
        classIdentifier: \"GenaiConfiguration\"
        identifier: \"{E062708C-0000-C817-9209-7AA8350812CF}\"
        properties: [
          {GenaiAccessCode: \"ClientManaged\"},
          {GenaiServiceUrl: \"https://content-assistant-svc.'${CP4BA_INST_NAMESPACE}'.svc.cluster.local:9443\"},
          {GenaiLLMDefaultModel: \"'${CP4BA_INST_CCXAI_MODEL_NAME}'\"},
          {GenaiEmbeddingModelName: \"'${CP4BA_INST_CCXAI_MODEL_EMBEDDING_NAME}'\"},
          {GenaiPreferredIndexingExtractFormat: \"markdown\"},
          {GenaiPreferredInferenceExtractFormat: \"markdown\"},
          {GenaiPreferredSummaryExtractFormat: \"markdown\"}
        ]
        actions: [{type: UPDATE}]
      ) {
        properties(includes: [\"GenaiAccessCode\",\"GenaiServiceUrl\", \"GenaiLLMDefaultModel\", \"GenaiEmbeddingModelName\"]) {
          alias
          value
        }
      }
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")
  _ERRORS=$(echo $RESPONSE | jq .errors)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then
    log_info "  Activated/Updated GenaiConfiguration for objectstore '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}'"
    log_info "  AccessCode: ${_CLR_YELLOW}ClientManaged${_CLR_GREEN}"
    log_info "  Service: ${_CLR_YELLOW}content-assistant-svc${_CLR_GREEN}"
    log_info "  Default model: ${_CLR_YELLOW}${CP4BA_INST_CCXAI_MODEL_NAME}${_CLR_GREEN}"
    log_info "  Embedding model: ${_CLR_YELLOW}${CP4BA_INST_CCXAI_MODEL_EMBEDDING_NAME}${_CLR_GREEN}"    
  else
    _ERR_MSG=$(echo ${_ERRORS} | jq .[0].extensions.serverErrorMessage | sed 's/"//g')
    log_error "Cannot activate/modify GenaiConfiguration"
    log_error "  ERROR: ${_ERR_MSG}"
    return 1
  fi

  return 0
}

#------------------------------------------------------
# graphQlGetPropertyDescriptionsSymName() {
#   _OS_NAME=$1
#   _CLASS_NAME=$2
# 
#   _DATA='{
#     "query": "{
#       classDescription(
#         repositoryIdentifier: \"'${_OS_NAME}'\"
#         identifier: \"'${_CLASS_NAME}'\") 
#       {
#         id
#         propertyDescriptions(filter: {isHidden:false, isSystemOwned:false})
#         {
#           symbolicName
#         }    
#       }
#     }"
#   }'
#   echo $_DATA
#   url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
#   RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
#               -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")
#   echo ${RESPONSE} | jq .data.classDescription.propertyDescriptions[]
# }


#------------------------------------------------------
graphQlEnableVectorIndexingSubs() {
  _OS_NAME=$1
  _OS_ID=$2
  _OBJ_DOCUMENT_CLASS_ID=$3
  _CLASS_NAME=$4

# TBD check if exists then skip

  _DATA='{
    "query": "mutation {
      changeObject(
        repositoryIdentifier: \"'${_OS_ID}'\"
        properties: [
          {DisplayName: \"Document Vector Index\"},
          {IncludeSubclassesRequested: true},
          {IsEnabled: true},
          {IsSynchronous: true}
        ]
        objectProperties: [
          {
            identifier: \"EventAction\", objectReferenceValue: {
              identifier: \"{9F3DD4AF-2186-40DF-8AAE-55B9B65BDDF1}\"
            }
          },
          {
            identifier: \"SubscriptionTarget\", objectReferenceValue: {
              classIdentifier: \"ClassDefinition\", identifier: \"'${_OBJ_DOCUMENT_CLASS_ID}'\"
            }
          },
          {
            identifier: \"SubscribedEvents\", dependentObjectListValue: {
              replace: [
                {objectProperties: [
                  {identifier: \"EventClass\", objectReferenceValue: {identifier: \"UpdateEvent\"}}
                ]},
                {objectProperties: [
                  {identifier: \"EventClass\", objectReferenceValue: {identifier: \"CheckinEvent\"}}
                ]}
              ]
            }
          }
        ]
        actions: [{type: CREATE, subCreateAction: {classId: \"ClassSubscription\"}}]
      ) {
        className
        properties(includes: [\"Id\",\"DisplayName\"]) {
          alias
          value
        }
      }
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")
  _ERRORS=$(echo $RESPONSE | jq .errors)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then
    log_info "Vector index subscription created for class '${_CLR_YELLOW}${_CLASS_NAME}${_CLR_GREEN}' in '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}'"
  else
    log_error "Cannot create vector index subscription for class '${_CLASS_NAME}' in objectstore '${_OS_NAME}'"
    echo ${_ERRORS} | jq .
    return 1
  fi

  return 0

}

#------------------------------------------------------
graphQlEnableSummarizationSubs() {
  _OS_NAME=$1
  _OS_ID=$2
  _OBJ_DOCUMENT_CLASS_ID=$3
  _CLASS_NAME=$4

  _DATA='{
    "query": "mutation {
      changeObject(
        repositoryIdentifier: \"'${_OS_ID}'\"
        properties: [
          {DisplayName: \"Document Summary\"},
          {IncludeSubclassesRequested: true},
          {IsEnabled: true},
          {IsSynchronous: true}
        ]
        objectProperties: [
          {
            identifier: \"EventAction\", objectReferenceValue: {
              identifier: \"{C3A08824-B416-49D7-815A-00715B12E4C2}\"
            }
          },
          {
            identifier: \"SubscriptionTarget\", objectReferenceValue: {
              classIdentifier: \"ClassDefinition\", identifier: \"'${_OBJ_DOCUMENT_CLASS_ID}'\"
            }
          },
          {
            identifier: \"SubscribedEvents\", dependentObjectListValue: {
              replace: [
                {objectProperties: [
                  {identifier: \"EventClass\", objectReferenceValue: {identifier: \"UpdateEvent\"}}
                ]},
                {objectProperties: [
                  {identifier: \"EventClass\", objectReferenceValue: {identifier: \"CheckinEvent\"}}
                ]}
              ]
            }
          }
        ]
        actions: [{type: CREATE, subCreateAction: {classId: \"ClassSubscription\"}}]
      ) {
        className
        properties(includes: [\"Id\",\"DisplayName\"]) {
          alias
          value
        }
      }    
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")
  _ERRORS=$(echo $RESPONSE | jq .errors)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then
    log_info "Summarization subscription created for class '${_CLR_YELLOW}${_CLASS_NAME}${_CLR_GREEN}' in '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}'"
  else
    log_error "Cannot create summarization subscription for class '${_CLASS_NAME}' in objectstore '${_OS_NAME}'"
    echo ${_ERRORS} | jq .
    return 1
  fi

  return 0

}

#-----------------------------------------------------------------
createGlobalCACert() {
  if [[ ! -z "${CP4BA_INST_SECRET_NAME_GLOBAL_CA}" ]]; then
    _CERT_FOLDER_NAME="cert-${CP4BA_INST_SECRET_NAME_GLOBAL_CA}-$USER-$RANDOM"
    _CRT_TARGET_FOLDER="${_INST_TMP_FOLDER}/${_CERT_FOLDER_NAME}"
    mkdir -p "${_CRT_TARGET_FOLDER}"
    ../../cp4ba-installations/scripts/cp4ba-create-certificates.sh -c $_CFG -t "${_CRT_TARGET_FOLDER}" -s "cp4ba-global" -l "cp4ba-global"
    if [[ $? -eq 0 ]]; then

      oc delete secret -n ${CP4BA_INST_NAMESPACE} ${CP4BA_INST_SECRET_NAME_GLOBAL_CA} 2>/dev/null 1>/dev/null

      oc create secret -n ${CP4BA_INST_NAMESPACE} tls ${CP4BA_INST_SECRET_NAME_GLOBAL_CA} --cert="${_CRT_TARGET_FOLDER}/ca.cert" --key="${_CRT_TARGET_FOLDER}/ca.key" 2>/dev/null 1>/dev/null

      rm -fr "${_CRT_TARGET_FOLDER}"
    else
      log_error "Cannot create global certificate for secret '${CP4BA_INST_SECRET_NAME_GLOBAL_CA}'"
      exit 1
    fi
  fi
}

#-----------------------------------------------------------------
createDefaultCACert() {
  if [[ ! -z "${CP4BA_INST_SECRET_NAME_DEFAULT_CA}" ]]; then
    _INGRESCONTROLLER_NAME=$(oc get ingresscontrollers.operator.openshift.io -n openshift-ingress-operator --no-headers | awk '{print $1}')
    if [[ ! -z "${_INGRESCONTROLLER_NAME}" ]]; then
      _INGRESCONTROLLER_CERT_NAME=$(oc get ingresscontrollers.operator.openshift.io -n openshift-ingress-operator ${_INGRESCONTROLLER_NAME} -o jsonpath="{.spec.defaultCertificate.name}" | sed 's/"//g')
      if [[ ! -z "${_INGRESCONTROLLER_CERT_NAME}" ]]; then
        _SEC_KEY=$(oc get secret $_INGRESCONTROLLER_CERT_NAME -n openshift-ingress -o jsonpath="{.data.tls\.key}" | base64 -d)
        _SEC_CRT=$(oc get secret $_INGRESCONTROLLER_CERT_NAME -n openshift-ingress -o jsonpath="{.data.tls\.crt}" | base64 -d)

        if [[ ! -z "${_SEC_KEY}" && ! -z "${_SEC_CRT}" ]]; then
          _FILE_PREFIX="cert-${CP4BA_INST_SECRET_NAME_DEFAULT_CA}-$USER-$RANDOM"
          _KEY_FILE="${_INST_TMP_FOLDER}/${_FILE_PREFIX}.key"
          _CRT_FILE="${_INST_TMP_FOLDER}/${_FILE_PREFIX}.crt"
          echo "${_SEC_KEY}" > "${_KEY_FILE}"
          echo "${_SEC_CRT}" > "${_CRT_FILE}"

          oc delete secret -n ${CP4BA_INST_NAMESPACE} ${CP4BA_INST_SECRET_NAME_DEFAULT_CA} 2>/dev/null 1>/dev/null

          # Opaque, only CRT
          oc create secret generic -n ${CP4BA_INST_NAMESPACE} ${CP4BA_INST_SECRET_NAME_DEFAULT_CA} --from-file=tls.crt="${_CRT_FILE}" 2>/dev/null 1>/dev/null

          rm "${_KEY_FILE}"
          rm "${_CRT_FILE}"
        else
          log_error "Cannot obtain cert/key for ingress certificate"
          exit 1
        fi
      else
        log_error "Cannot find ingress controller certificate name"
        exit 1
      fi
    else
      log_error "Cannot find ingress controller name"
      exit 1
    fi
  fi
}


#-------------------------------
getClusterDomain() {
  _CPD_FQDN=$(oc get route -n ${CP4BA_INST_NAMESPACE} cpd -o jsonpath="{.spec.host}" 2>/dev/null)
  IFS="." read -r skipIt1 skipIt2 _CLUSTER_DOMAIN <<< "${_CPD_FQDN}"
  unset IFS
  if [[ -z "${_CLUSTER_DOMAIN}" ]]; then
    log_error "Cannot obtain OCP cluster domain name using 'cpd' route in '${CP4BA_INST_NAMESPACE}'"
    exit 1
  fi
}

#-------------------------------
getAdminZenToken() {
  _ROUTE_NAME="platform-id-provider"

  # get admin URL
  CONSOLE_HOST="https://"$(oc get route -n ${CP4BA_INST_NAMESPACE} ${_ROUTE_NAME} -o jsonpath="{.spec.host}")
  PAK_HOST="https://"$(oc get route -n ${CP4BA_INST_NAMESPACE} cpd -o jsonpath="{.spec.host}")

  if [[ -z "${CONSOLE_HOST}" || -z "${PAK_HOST}" ]]; then
    log_error "Cannot obtain pak console url."
    exit 1
  fi

  # get IAM access token
  IAM_ACCESS_TK=$(curl -sk -X POST -H "Content-Type: application/x-www-form-urlencoded;charset=UTF-8" \
        -d "grant_type=password&username=${CP4BA_INST_PAKBA_ADMIN_USER}&password=${CP4BA_INST_PAKBA_ADMIN_PWD}&scope=openid" \
        ${CONSOLE_HOST}/idprovider/v1/auth/identitytoken | jq -r .access_token)
  if [[ -z "${IAM_ACCESS_TK}" ]]; then
    log_error "Cannot obtain IAM access token."
    exit 1
  fi

  ZEN_TK=$(curl -sk "${PAK_HOST}/v1/preauth/validateAuth" -H "username:${CP4BA_INST_PAKBA_ADMIN_USER}" -H "iam-token: ${IAM_ACCESS_TK}" | jq -r .accessToken)
  if [[ -z "${ZEN_TK}" ]]; then
    log_error "Cannot obtain ZEN access token."
    exit 1
  fi

}

#-----------------------------------------------------------------
createCACMSSecrets() {
  log_info "Create CACMS secrets"

  #----------------
  oc delete secret -n ${CP4BA_INST_NAMESPACE} "${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME}-vector-db-creds" 2> /dev/null 1> /dev/null

  oc create secret generic -n ${CP4BA_INST_NAMESPACE} "${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME}-vector-db-creds" \
    --from-literal=VECTOR_DATABASE_USER_ID="genai-service-user" \
    --from-literal=VECTOR_DATABASE_USER_PASSWORD="${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_ADMIN_PASSWORD}" 2>/dev/null 1>/dev/null

  oc label secret -n ${CP4BA_INST_NAMESPACE} "${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME}-vector-db-creds" cas.ibm.com/backup-type=mandatory 2> /dev/null 1> /dev/null

  #----------------
  oc delete secret -n ${CP4BA_INST_NAMESPACE} ibm-content-assistant-secret 2> /dev/null 1> /dev/null

  oc create secret generic -n ${CP4BA_INST_NAMESPACE} ibm-content-assistant-secret \
    --from-literal=AI_PROVIDER_API_KEY_WATSONXPROD="${CP4BA_INST_CACMS_AIPROVIDER_API_KEY}" \
    --from-literal=AI_PROVIDER_SPACE_ID_WATSONXPROD="${CP4BA_INST_CACMS_AIPROVIDER_SPACE_ID}" 2>/dev/null 1>/dev/null

  oc label secret -n ${CP4BA_INST_NAMESPACE} ibm-content-assistant-secret cas.ibm.com/backup-type=mandatory 2> /dev/null 1> /dev/null

  #----------------
  _CACMS_TMP_PEM="${_INST_TMP_FOLDER}/cp4ba-cacms-pem-$RANDOM"
  openssl genrsa -passout pass:"${CP4BA_INST_CACMS_CAS_ADMIN_KEY_PASS_CERT}" -aes256 -out "${_CACMS_TMP_PEM}" 2048 2> /dev/null 1> /dev/null

  oc delete secret -n ${CP4BA_INST_NAMESPACE} ibm-content-assistant-admin-key-secret 2> /dev/null 1> /dev/null

  oc create secret generic -n ${CP4BA_INST_NAMESPACE} ibm-content-assistant-admin-key-secret \
    --from-literal=ACCESS_TOKEN_KEY_PASSPHRASE="${CP4BA_INST_CACMS_CAS_ADMIN_KEY_PASS_CERT}" \
    --from-file=admin_key.pem="${_CACMS_TMP_PEM}" 2>/dev/null 1>/dev/null

  oc label secret -n ${CP4BA_INST_NAMESPACE} ibm-content-assistant-admin-key-secret cas.ibm.com/backup-type=mandatory 2> /dev/null 1> /dev/null

  rm "${_CACMS_TMP_PEM}" 2> /dev/null 1> /dev/null
}

#-----------------------------------------------------------------
createCACMSCluster() {
  log_info "Create CACMS cluster"

  #----------------
  oc delete casclusters.cas.ibm.com -n ${CP4BA_INST_NAMESPACE} ${CP4BA_INST_CACMS_CAS_CR_NAME} 2> /dev/null 1> /dev/null

if [[ -z "${CP4BA_INST_CACMS_CAS_SECRET_NAME}" ]]; then
  export CP4BA_INST_CACMS_CAS_SECRET_NAME="icp4a-root-ca"
fi

# https://www.ibm.com/docs/en/cacms/1.0.x?topic=reference-content-assistant-parameters
cat <<EOF | oc create -f - 2>/dev/null 1>/dev/null
apiVersion: cas.ibm.com/v1
kind: CASCluster
metadata:
  name: ${CP4BA_INST_CACMS_CAS_CR_NAME}
  namespace: ${CP4BA_INST_NAMESPACE}
  labels:
    app.kubernetes.io/instance: ibm-cas
    app.kubernetes.io/managed-by: ibm-cas
    app.kubernetes.io/name: ibm-cas
    release: ${CP4BA_INST_CACMS_CAS_RELEASE}
spec:
  appVersion: ${CP4BA_INST_CACMS_CAS_APPVER}
  license:
    accept: true
  shared_configuration:
    image_pull_secrets:
      - ibm-entitlement-key
    root_ca_secret: ${CP4BA_INST_CACMS_CAS_SECRET_NAME}
    sc_cas_license_type: ${CP4BA_INST_CACMS_CAS_LICENSE_TYPE}
    sc_deployment_platform: ${CP4BA_INST_CACMS_CAS_DEPLOYMENT_PLATF}
    sc_deployment_profile_size: ${CP4BA_INST_CACMS_CAS_PROFILE_SIZE}
    sc_image_repository: cp.icr.io
    storage_configuration:
      sc_slow_file_storage_classname: ${CP4BA_INST_SC_FILE}
    trusted_certificate_list:
      - ${CP4BA_INST_CACMS_CAS_SECRET_NAME}
      - ${CP4BA_INST_OPENSEARCH_CUSTOM_CERT_SECRET_NAME}
      - ${CP4BA_INST_CCXAI_SECRET_NAME_GLOBAL_CA}
      - ${CP4BA_INST_CCXAI_SECRET_NAME_DEFAULT_CA}
      - ${CP4BA_INST_CCXAI_COS_BUCKET_URL_CERT_SECRET_NAME}
      - ${CP4BA_INST_CCXAI_IAM_URL_CERT_SECRET_NAME}
  vector_database:
    vector_database_auth_type: BASICAUTH
    vector_database_certificate: "${CP4BA_INST_OPENSEARCH_CUSTOM_CERT_SECRET_NAME}"
    vector_database_secret_name: "${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME}-vector-db-creds"
    vector_database_ssl_enabled: true
    vector_database_type: opensearch
    vector_database_url: 'https://${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME}.${CP4BA_INST_NAMESPACE}.svc.cluster.local:9200'
EOF

}

waitCACMSClusterReady() {
  log_info "Wait for Content Assistant cluster readiness"

  counter=0
  timeout=60
  while [ $counter -lt $timeout ];
  do
  _CAS_READY=$(oc get casclusters.cas.ibm.com -n ${CP4BA_INST_NAMESPACE} ${CP4BA_INST_CACMS_CAS_CR_NAME} -o jsonpath="{.status.conditions}" 2>/dev/null | jq '.[] | select(.type=="PostDeployCompleted").status' 2>/dev/null | sed 's/"//g')

    if [[ "${_CAS_READY}" = "True" ]]; then
      break
    else
      sleep 1  
    fi
    counter=$((counter + 1))
  done

}

#-----------------------------------------------------------------
createResourceFromFile() {
  _FNAME=$1
  _IS_METERING=$2

  if [[ "${_IS_METERING}" = "true" ]]; then
    if [[ -d "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors/usage-metering" ]]; then
      _FNAME_FULL_PATH=$(find "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors/usage-metering" -name "${_FNAME}") 2>/dev/null
    else
      log_warning "No usage-metering in installation package, skip '${_FNAME}' installation"
      return 0
    fi
  else
    if [[ -d "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors/usage-metering" ]]; then
      _FNAME_FULL_PATH=$(find "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors" -name "${_FNAME}" | grep -v "usage-metering" ) 2>/dev/null
    else
      _FNAME_FULL_PATH=$(find "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors" -name "${_FNAME}") 2>/dev/null
    fi
  fi

  if [[ -f "${_FNAME_FULL_PATH}" ]]; then
    log_info "Create CAS resource '${_CLR_YELLOW}${_FNAME}${_CLR_GREEN}'"
    oc create -f "${_FNAME_FULL_PATH}" 2>/dev/null 1>/dev/null
  else
    log_error "Cannot find file '${_FNAME}'"
  fi
}

#-----------------------------------------------------------------
updateNamespaceAndCreateResourceFromFile() {
  _FNAME=$1
  _NS=$2
  _IS_METERING=$3

  if [[ "${_IS_METERING}" = "true" ]]; then
    if [[ -d "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors/usage-metering" ]]; then
      _FNAME_FULL_PATH=$(find "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors/usage-metering" -name "${_FNAME}") 2>/dev/null
    else
      log_warning "No usage-metering in installation package, skip '${_FNAME}' installation"
      return 0
    fi
  else
    if [[ -d "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors/usage-metering" ]]; then
      _FNAME_FULL_PATH=$(find "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors" -name "${_FNAME}" | grep -v "usage-metering" ) 2>/dev/null
    else
      _FNAME_FULL_PATH=$(find "${CP4BA_INST_CACMS_PACKAGE_FOLDER}/descriptors" -name "${_FNAME}") 2>/dev/null
    fi
  fi

  if [[ -f "${_FNAME_FULL_PATH}" ]]; then
    log_info "Create CAS resource '${_CLR_YELLOW}${_FNAME}${_CLR_GREEN}' for namespace '${_CLR_YELLOW}${_NS}${_CLR_GREEN}'"
    cat "${_FNAME_FULL_PATH}" | sed 's/REPLACE_NAMESPACE/'${_NS}'/g' | oc apply -f - 2>/dev/null 1>/dev/null
  else
    log_error "Cannot find file '${_FNAME}'"
  fi
}

#-----------------------------------------------------------------
installCACMSOperator() {
  log_info "Create CACMS operator"

  #----------------
  if [[ "${CP4BA_INST_CACMS_INSTALL_USAGE_METERING}" = "true" ]]; then
    # usage-metering
    log_warning "Usage metering installation to be implemented"

    # verify how to build secrets and adminurer
    # createResourceFromFile "???" "${CP4BA_INST_CACMS_INSTALL_USAGE_METERING}"
    
    # updateNamespaceAndCreateResourceFromFile "???" "${CP4BA_INST_NAMESPACE}" "${CP4BA_INST_CACMS_INSTALL_USAGE_METERING}"
  fi

  if [[ ! -z "${CP4BA_INST_CACMS_PACKAGE_FOLDER}" ]]; then
    createResourceFromFile "cas_v1_cas_crd.yaml"
    createResourceFromFile "service_account.yaml"
    createResourceFromFile "role.yaml"
    createResourceFromFile "role_binding.yaml"
    createResourceFromFile "catalogsource.yaml"
    
    #----------------
    _OG_COUNT=$(oc get operatorgroups.operators.coreos.com -n ${CP4BA_INST_NAMESPACE} --no-headers 2>/dev/null | wc -l)
    if [[ $_OG_COUNT -eq 0 ]]; then
      updateNamespaceAndCreateResourceFromFile "operator_group.yaml" "${CP4BA_INST_NAMESPACE}"
    fi

    #----------------
    updateNamespaceAndCreateResourceFromFile "subscription.yaml" "${CP4BA_INST_NAMESPACE}"

    log_info "Wait for '${_CLR_YELLOW}ibm-content-assistant-operator${_CLR_GREEN}' pod readiness"
    while true;
    do
      _CACMS_OPERATOR_POD=$(oc get pod -n ${CP4BA_INST_NAMESPACE} 2>/dev/null | grep ibm-content-assistant-operator | awk '{print $1}')
      if [[ ! -z "${_CACMS_OPERATOR_POD}" ]]; then
        _CACMS_OPERATOR_STATUS=$(oc get pod -n ${CP4BA_INST_NAMESPACE} ${_CACMS_OPERATOR_POD} -o jsonpath="{.status.phase}"  2>/dev/null)
        if [[ "${_CACMS_OPERATOR_STATUS}" = "Running" ]]; then
          break
        fi
      fi
    done
  else
    log_error "Cannot find operators definition files using folder '${CP4BA_INST_CACMS_PACKAGE_FOLDER}'"
    exit 1
  fi
}

#-----------------------------------------------------------------
waitOpenSearchClusterReady() {
  log_info "Wait for OpenSearch cluster readiness"
  while true;
  do
    _OS_AVAILABLE=$(oc get clusters.opensearch.cloudpackopen.ibm.com -n ${CP4BA_INST_NAMESPACE} ${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME} --no-headers -o jsonpath="{.status.phase}" 2>/dev/null | sed 's/"//g')

    if [[ "${_OS_AVAILABLE}" = "Available" ]]; then
      break
    else
      sleep 1  
    fi
  done

  _NUM_POD_READY=0
  while [[ $_NUM_POD_READY -lt 3 ]]
  do
    sleep 1
    _NUM_POD_READY=$(oc get pod -n ${CP4BA_INST_NAMESPACE} | grep ${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME} | grep Running | wc -l)

  done

  _SERVICE=0
  while [[ $_SERVICE -lt 1 ]]
  do
    sleep 1
    _SERVICE=$(oc get svc ${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME} -n ${CP4BA_INST_NAMESPACE} --no-headers  2>/dev/null | wc -l)

  done

  while true;
  do
    _OS_CONDITIONS_AVAILABLE=$(oc get clusters.opensearch.cloudpackopen.ibm.com -n ${CP4BA_INST_NAMESPACE} ${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME} -o jsonpath="{.status.conditions}" 2>/dev/null  | jq '.[] | select(.type=="Available").status' | sed 's/"//g')

    if [[ "${_OS_CONDITIONS_AVAILABLE}" = "True" ]]; then
      break
    else
      sleep 1  
    fi
  done

}


#-----------------------------------------------------------------
cacmsRemoveResources() {
  oc delete casclusters.cas.ibm.com -n ${CP4BA_INST_NAMESPACE} ${CP4BA_INST_CACMS_CAS_CR_NAME} 2> /dev/null 1> /dev/null
  oc delete secret -n ${CP4BA_INST_NAMESPACE} "${CP4BA_INST_OPENSEARCH_CUSTOM_CLUSTER_NAME}-vector-db-creds" 2> /dev/null 1> /dev/null
  oc delete secret -n ${CP4BA_INST_NAMESPACE} ibm-content-assistant-secret 2> /dev/null 1> /dev/null
  oc delete secret -n ${CP4BA_INST_NAMESPACE} ibm-content-assistant-admin-key-secret 2> /dev/null 1> /dev/null
  oc delete secret -n ${CP4BA_INST_NAMESPACE} ibm-content-assistant-api-keys-secret 2> /dev/null 1> /dev/null
  
}

#-----------------------------------------------------------------
cacmsDeployAIServices() {
  # see version/release vars: CP4BA_INST_CCXAI_RELEASE, CP4BA_INST_CCXAI_APPVER
  # https://github.com/ibm-ecm/ibm-content-cortex-containers
  # https://github.com/ibm-ecm/ibm-content-cortex-containers/tree/26.0.2/descriptors/content-cortex/ai-services
  # curl -sLO https://github.com/ibm-ecm/ibm-content-cortex-containers/archive/refs/tags/26.0.2.zip

  # controlled by: ibm-ccx-ai-services-operator
  # owner of: ibm-core-mcp-server-deploy, ibm-reasoning-service-deploy
  log_info "Deploy CCXAIServices"

  local _ERR=0
  if [[ -z "${CP4BA_INST_SECRET_NAME_GLOBAL_CA}" ]]; then
    _ERR=1
  fi
  if [[ -z "${CP4BA_INST_SECRET_NAME_DEFAULT_CA}" ]]; then
    _ERR=1
  fi
  if [[ $_ERR -eq 1 ]]; then
    log_error "CP4BA_INST_SECRET_NAME_GLOBAL_CA and CP4BA_INST_SECRET_NAME_DEFAULT_CA secret names must be defined"
    exit 1
  fi

  resourceExist "${CP4BA_INST_NAMESPACE}" "secret" "${CP4BA_INST_SECRET_NAME_GLOBAL_CA}"
  if [ $? -eq 0 ]; then
    log_error "Secret '${CP4BA_INST_SECRET_NAME_GLOBAL_CA}' not present in namespace '${CP4BA_INST_NAMESPACE}'"
    _ERR=1
  fi

  resourceExist "${CP4BA_INST_NAMESPACE}" "secret" "${CP4BA_INST_SECRET_NAME_DEFAULT_CA}"
  if [ $? -eq 0 ]; then
    log_error "Secret '${CP4BA_INST_SECRET_NAME_DEFAULT_CA}' not present in namespace '${CP4BA_INST_NAMESPACE}'"
    _ERR=1
  fi
  if [[ $_ERR -eq 1 ]]; then
    log_error "This secret is created by 'cp4ba-create-secrets.sh' in different repo, may be you have to update al repositories from github"
    exit 1
  fi

  oc delete ccxaiservices.ccxaiservices.operator.ibm.com -n ${CP4BA_INST_NAMESPACE} ai-services 2>/dev/null 1>/dev/null

cat <<EOF | oc apply -f - 2>/dev/null 1>/dev/null
apiVersion: ccxaiservices.operator.ibm.com/v1
kind: CCXAIServices
metadata:
  name: ai-services
  namespace: ${CP4BA_INST_NAMESPACE}
  labels:
    app.kubernetes.io/instance: ibm-ccx-ai-services
    app.kubernetes.io/managed-by: ibm-ccx-ai-services
    app.kubernetes.io/name: ibm-ccx-ai-services
    release: ${CP4BA_INST_CCXAI_RELEASE}
spec:
  # Can be any of 26.0.x
  appVersion: ${CP4BA_INST_CCXAI_APPVER}
  license:
    accept: true

  shared_configuration:
    # CP4A | FNCM
    sc_deployment_context: "CP4A"
    sc_ccx_license_model: "${CP4BA_INST_CCXAI_LICENSE_MODEL}"
    image_pull_secrets:
      - ibm-entitlement-key
    sc_image_repository: cp.icr.io
    root_ca_secret: icp4a-root-ca #ai-services-root-ca
    sc_deployment_profile_size: "${CP4BA_INST_CCXAI_PROFILE_SIZE}"
    sc_redis_enable: false
    sc_vault_configuration:
      enable_external_secret_store: false
    sc_hugepages:
      enabled: false
      type: ""
      value: ""
    sc_enable_instana_metric_collection: false
    sc_generate_sample_network_policies: false
    trusted_certificate_list: [${CP4BA_INST_CCXAI_TRUSTED_CERT_LIST}]
    storage_configuration:
      sc_slow_file_storage_classname: "${CP4BA_INST_SC_FILE}"
      sc_block_storage_classname: "${CP4BA_INST_SC_BLOCK}"
    sc_is_multiple_az: true
    sc_enable_pdb: false
    show_sensitive_logs: true

  core_mcp_server_configuration:
    replica_count: 1
    core_mcp_production_setting:
      log_level: debug

  reasoning_service_configuration:
    replica_count: 1
    reasoning_service_production_setting:
      timezone: "Etc/UTC"
      # Options lower-case: DEBUG, INFO, WARNING, ERROR, CRITICAL
      log_level: debug
      mcp_client: debug             # MCP client communication logs
      api: debug                    # API endpoint logs
      agent_registry: debug         # Agent registry operations
      thread_manager: debug         # Thread management logs
      tool_registry: debug          # Tool registry operations
      auth: debug                # Authentication logs (warning+ only for security)
      basic_search: debug           # Basic search agent logs
      watsonx_search: debug         # Watson X search agent logs
      
      # Logging output configuration
      console_output: true
      file_output: false

  ## guided_search_mcp_server_configuration:
  ##   replica_count: 1

  ## legal_hold_mcp_server_configuration:
  ##   replica_count: 1

  ## redaction_mcp_server_configuration:
  ##   replica_count: 1

EOF
}

#-----------------------------------------------------------------
cacmsCreateMcpConfigMap() {
  log_info "Configuring MCP ConfigMap"

  # crea cm core-mcp-override-custom-configmap
  oc delete cm -n ${CP4BA_INST_NAMESPACE} core-mcp-override-custom-configmap 2>/dev/null 1>/dev/null

# _OIDCISSUER=$(curl -sk "https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/oidc/endpoint/OP/.well-known/openid-configuration" | jq .jwks_uri | sed 's/"//g')

cat <<EOF | oc apply -f - 2>/dev/null 1>/dev/null
apiVersion: v1
kind: ConfigMap
metadata:
  name: core-mcp-override-custom-configmap
  namespace: "${CP4BA_INST_NAMESPACE}"
data:
  AUTH_MODE: "dual"
  OIDC_CONFIG_URL: "https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/ccxai/mcpserver/.well-known/openid-configuration"
  OIDC_AUTHORIZATION_SERVER: "https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/idprovider/v1/auth"
  OIDC_JWKS_URL: "https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/auth/jwks"
  OIDC_ISSUER: "KNOXSSO,https://127.0.0.1:443/idauth/oidc/endpoint/OP"
  OIDC_REQUIRED_SCOPES: "openid,profile,email"
  MCP_SERVER_BASE_URL: "https://core-mcp-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}"
  IDP_CERT_PATH: ""
EOF
}

#-----------------------------------------------------------------
cacmsCreateProvidersConfigSecrets() {

  log_info "Create secrets for watsonx GenAI provider"

  if [[ -z "${CP4BA_INST_CCXAI_API_KEY}" || 
        -z "${CP4BA_INST_CCXAI_PRJ_ID}" ||
        -z "${CP4BA_INST_CCXAI_MODEL_NAME}" ||
        -z "${CP4BA_INST_CCXAI_PROVIDER_TEXT_EXTRACTION_URL}"
     ]]; then
    log_error "Empty values for secret 'ibm-providers-config-secret', reasoning service need it, update secret with correct values"
  fi

cat <<EOF | oc apply -f - 2>/dev/null 1>/dev/null
apiVersion: v1
kind: Secret
metadata:
  name: ibm-providers-config-secret
  namespace: "${CP4BA_INST_NAMESPACE}"
type: Opaque
stringData:
  providers_config.json: |
    {
      "active_llm": "watsonx_ai",
      "llms": {
        "watsonx_ai": {
          "provider": "watsonx",
          "api_key": "${CP4BA_INST_CCXAI_API_KEY}",
          "model": "${CP4BA_INST_CCXAI_MODEL_NAME}",
          "max_completion_tokens": ${CP4BA_INST_CCXAI_LLM_MAX_COMPLETION_TOKENS},
          "temperature": ${CP4BA_INST_CCXAI_LLM_TEMPERATURE},
          "url": "${CP4BA_INST_GENAI_WX_URL_PROVIDER}",
          "deployment_mode": "${CP4BA_INST_CCXAI_DEPLOYMENT_MODE}",
          "project_id": "${CP4BA_INST_CCXAI_PRJ_ID}"
        }
      }
    }
EOF

}

#-----------------------------------------------------------------
cacmsCheckPackages() {

  if [[ -z "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FULLPATH}" || ! -f "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FULLPATH}" ]]; then
    log_error "Cannot find installation file 'CP4BA_INST_CCXAI_INSTALL_PACKAGE_FULLPATH=${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FULLPATH}'"
    exit 1
  fi

  if [[ ! -z "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FIX_FULLPATH}" ]]; then
    if [[ ! -f "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FIX_FULLPATH}" ]]; then
      log_error "Cannot find installation fix file 'CP4BA_INST_CCXAI_INSTALL_PACKAGE_FIX_FULLPATH=${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FIX_FULLPATH}'"
      exit 1
    fi
  fi

  if [[ -z "${CP4BA_INST_CACMS_INSTALL_PACKAGE_FULLPATH}" || ! -f "${CP4BA_INST_CACMS_INSTALL_PACKAGE_FULLPATH}" ]]; then
    log_error "Cannot find installation file 'CP4BA_INST_CACMS_INSTALL_PACKAGE_FULLPATH=${CP4BA_INST_CACMS_INSTALL_PACKAGE_FULLPATH}'"
    exit 1
  fi

  if [[ -z "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}" ]]; then
    log_error "Target folder 'CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH' not defined"
    exit 1
  else
    mkdir -p "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}"
    if [[ ! -d "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}" ]]; then
      log_error "Cannot create folder '${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}'"
      exit 1
    fi
  fi

  return 0
}

#-----------------------------------------------------------------
cacmsExtractPackages() {

  log_info "Unpacking base packages"

  if [[ ! -f "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FULLPATH}" ]]; then
    log_error "Cannot find installation package '${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FULLPATH}'"
    exit 1
  fi
  if [[ ! -f "${CP4BA_INST_CACMS_INSTALL_PACKAGE_FULLPATH}" ]]; then
    log_error "Cannot find installation package '${CP4BA_INST_CACMS_INSTALL_PACKAGE_FULLPATH}'"
    exit 1
  fi


  unzip -o "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FULLPATH}" -d "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}" 2>/dev/null 1>/dev/null
  if [[ -f "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FIX_FULLPATH}" ]]; then
    log_info "Unpacking fix package '${_CLR_YELLOW}${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FIX_FULLPATH}${_CLR_GREEN}'"
    unzip -o "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FIX_FULLPATH}" -d "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}" 2>/dev/null 1>/dev/null
  else
    if [[ -z "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FIX_FULLPATH}" ]]; then
      log_info "No fix package defined"
    else
      log_error "Cannot find installation fix package '${CP4BA_INST_CCXAI_INSTALL_PACKAGE_FIX_FULLPATH}'"
      exit 1
    fi
  fi

  log_info "Unpacking fix package '${_CLR_YELLOW}${CP4BA_INST_CACMS_INSTALL_PACKAGE_FULLPATH}${_CLR_GREEN}'"
  unzip -o "${CP4BA_INST_CACMS_INSTALL_PACKAGE_FULLPATH}" -d "${CP4BA_INST_CACMS_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}" 2>/dev/null 1>/dev/null

  return 0
}

#-----------------------------------------------------------------
cacmsRemovePackage() {
  if [[ ! -z "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}" ]]; then
    if [[ -d "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}" ]]; then
      log_info "Remove temporary contents from '${_CLR_YELLOW}${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}${_CLR_GREEN}'"
      rm -fr "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}"
    fi
  fi
  if [[ ! -z "${CP4BA_INST_CACMS_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}" ]]; then
    if [[ -d "${CP4BA_INST_CACMS_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}" ]]; then
      log_info "Remove temporary contents from '${_CLR_YELLOW}${CP4BA_INST_CACMS_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}${_CLR_GREEN}'"
      rm -fr "${CP4BA_INST_CACMS_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}"
    fi
  fi
  return 0
}

#-----------------------------------------------------------------
_restartDeployment() {
  _DEPLOYMENT_NAME=$1
  _POD_COUNT=$(oc get pods -n ${CP4BA_INST_NAMESPACE} | grep "${_DEPLOYMENT_NAME}" | wc -l)
  log_info "Restarting pods for deployment '${_CLR_YELLOW}${_DEPLOYMENT_NAME}${_CLR_GREEN}' (${_CLR_YELLOW}${_POD_COUNT}${_CLR_GREEN} pods)"
  oc get pods -n ${CP4BA_INST_NAMESPACE} 2>/dev/null | grep "${_DEPLOYMENT_NAME}" | awk '{print $1}' | xargs oc delete pod -n ${CP4BA_INST_NAMESPACE} 2>/dev/null 2>/dev/null 1>/dev/null
  return 0
}

#-----------------------------------------------------------------
_waitDeploymentReady() {
  _DEPLOYMENT_NAME=$1
  _TIME_LIMIT=$2
  _TIME_INTERVAL=1
  _MAX_TIME_INTERVAL=300
  _TICK=0
  if [[ ! -z "$_TIME_LIMIT" && $_TIME_LIMIT -ge 0 && $_TIME_LIMIT -le 300 ]]; then
    _MAX_TIME_INTERVAL=$_TIME_LIMIT
  fi

  log_info "Wait for '${_CLR_YELLOW}${_DEPLOYMENT_NAME}${_CLR_GREEN}' deployment readiness (max ${_CLR_YELLOW}$_MAX_TIME_INTERVAL${_CLR_GREEN} secs.)"
  while [[ $_TICK -lt $_MAX_TIME_INTERVAL ]]; do
    resourceExist "${CP4BA_INST_NAMESPACE}" "deployment" "${_DEPLOYMENT_NAME}"
    if [[ $? -eq 1 ]]; then
      break
    fi
    _TICK=$((_TICK + 1))
    sleep $_TIME_INTERVAL
  done

  while [[ $_TICK -lt $_MAX_TIME_INTERVAL ]]; do
    _ST_JSON=$(oc get deployment -n ${CP4BA_INST_NAMESPACE} ${_DEPLOYMENT_NAME} -o jsonpath="{.status.conditions}" 2>/dev/null)
    if [[ ! -z "${_ST_JSON}" ]]; then
      break
    fi
    _TICK=$((_TICK + 1))
    sleep $_TIME_INTERVAL
  done

  _IS_AVAILABLE=""
  while [[ $_TICK -lt $_MAX_TIME_INTERVAL ]]; do
    _AVAILABLE_CONDITION=$(oc get deployment -n ${CP4BA_INST_NAMESPACE} ${_DEPLOYMENT_NAME} -o jsonpath="{.status.conditions}" 2>/dev/null | jq '.[] | select(.type=="Available")' 2>/dev/null)
    if [[ ! -z "${_AVAILABLE_CONDITION}" ]]; then
      _IS_AVAILABLE=$(echo ${_AVAILABLE_CONDITION} | jq .status | sed 's/"//g')
      if [[ "${_IS_AVAILABLE}" = "True" ]]; then
        break
      fi
    fi
    _TICK=$((_TICK + 1))
    sleep $_TIME_INTERVAL
  done

  while [[ $_TICK -lt $_MAX_TIME_INTERVAL ]]; do
    _READY_REPLICAS=$(oc get deployment -n ${CP4BA_INST_NAMESPACE} ${_DEPLOYMENT_NAME} -o jsonpath="{.status}" | jq  'del(.conditions)' | jq .readyReplicas)
    _REPLICAS=$(oc get deployment -n ${CP4BA_INST_NAMESPACE} ${_DEPLOYMENT_NAME} -o jsonpath="{.status}" | jq  'del(.conditions)' | jq .replicas)
    
    if [[ ! -z "${_READY_REPLICAS}" ]]; then
      if [[ "${_READY_REPLICAS}" = "${_REPLICAS}" ]]; then
        break
      fi
    fi
    _TICK=$((_TICK + 1))
    sleep $_TIME_INTERVAL
  done
  return 1
}

_restartAndWaitDeployment() {
  _DEPLOYMENT_NAME=$1
  _restartDeployment "${_DEPLOYMENT_NAME}" 
  _waitDeploymentReady "${_DEPLOYMENT_NAME}"
}

_waitJobCompleted() {

  _JOB_NAME=$1

  log_info "Wait for '${_CLR_YELLOW}${_JOB_NAME}${_CLR_GREEN}' job completion"
  while true; do
    resourceExist "${CP4BA_INST_NAMESPACE}" "job" "${_JOB_NAME}"
    if [[ $? -eq 1 ]]; then
      break
    fi
    sleep 1
  done

  _SUCCEEDED_CONDITION=""
  while true; 
  do
    _SUCCEEDED_CONDITION=$(oc get job -n ${CP4BA_INST_NAMESPACE} ${_JOB_NAME} -o jsonpath="{.status.succeeded}" 2>/dev/null)
    if [[ "${_SUCCEEDED_CONDITION}" = "1" ]]; then
      break
    fi
    sleep 1
  done

  return 0
}

#-----------------------------------------------------------------
waitDeploymentsAndJobs() {
  log_info "Wait for required Deployments to be ready"

  _NAME="${CP4BA_INST_CR_NAME}-cpe-deploy"
  _waitDeploymentReady "${_NAME}"
  #log_info "Deployment '${_CLR_YELLOW}${_NAME}${_CLR_GREEN}' ready"
  
  _NAME="${CP4BA_INST_CR_NAME}-navigator-deploy"
  _waitDeploymentReady "${_NAME}"
  #log_info "Deployment '${_CLR_YELLOW}${_NAME}${_CLR_GREEN}' ready"
  
  _NAME="${CP4BA_INST_CR_NAME}-graphql-deploy"
  _waitDeploymentReady "${_NAME}"
  #log_info "Deployment '${_CLR_YELLOW}${_NAME}${_CLR_GREEN}' ready"
  
  _NAME="${CP4BA_INST_CR_NAME}-cmis-deploy"
  _waitDeploymentReady "${_NAME}"
  #log_info "Deployment '${_CLR_YELLOW}${_NAME}${_CLR_GREEN}' ready"
  
  log_info "Wait for required Jobs to be completed"

  while true;
  do
    _NAME=$(oc get job -n ${CP4BA_INST_NAMESPACE} 2>/dev/null | grep case-init-job | awk '{print $1}')
    if [[ ! -z "${_NAME}" ]]; then
      break
    else 
      sleep 5
    fi
  done
  _waitJobCompleted "${_NAME}"
  #log_info "Job '${_CLR_YELLOW}${_NAME}${_CLR_GREEN}' completed"

  log_info "All required Deployments/Jobs ready/completed"
}


#-----------------------------------------------------------------
cacmsAIServicesMetadataCopyToCPEPod() {
  log_info "Copy metadata to CPE pod"

  _SRC_FOLDER="${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}"
  _SERVICE_NAME="http://127.0.0.1:9080/wsi/FNCEWS40MTOM"
  _DOMAIN_NAME="P8DOMAIN"

  # search cpe-deploy pod
  _CPE_POD_NAME=$(oc get pod -n ${CP4BA_INST_NAMESPACE} | grep "${CP4BA_INST_CR_NAME}-cpe-deploy-" | head -n 1 | awk '{print $1}')
  if [[ ! -z "${_CPE_POD_NAME}" ]]; then

    log_info "Working on CPE pod '${_CLR_YELLOW}${_CPE_POD_NAME}${_CLR_GREEN}' at '${_CLR_YELLOW}/tmp/ccx-ai-services-metadata${_CLR_GREEN}'"

    # copy metadata folder into pod
    oc cp "${_SRC_FOLDER}/ccx-ai-services-metadata" -n ${CP4BA_INST_NAMESPACE} ${_CPE_POD_NAME}:/tmp/ 2>/dev/null 1>/dev/null
    oc rsh -n ${CP4BA_INST_NAMESPACE} ${_CPE_POD_NAME} chmod +x /tmp/ccx-ai-services-metadata/ccx_ai_metadata.sh 2>/dev/null 1>/dev/null

cat <<EOF > ${_SRC_FOLDER}/run-config.sh
#!/bin/bash
cd /tmp/ccx-ai-services-metadata 
./ccx_ai_metadata.sh create CE_metadata.xml
./ccx_ai_metadata.sh insert MessageLoader.xml
echo "Last run of run-config.sh - $(date)" >> /tmp/run-config.log
exit 0
EOF

    # copy utility script into pod
    oc cp ${_SRC_FOLDER}/run-config.sh -n ${CP4BA_INST_NAMESPACE} ${_CPE_POD_NAME}:/tmp/ccx-ai-services-metadata/ 2>/dev/null 1>/dev/null
    oc rsh -n ${CP4BA_INST_NAMESPACE} ${_CPE_POD_NAME} chmod +x /tmp/ccx-ai-services-metadata/run-config.sh 2>/dev/null 1>/dev/null

    _TMP_LOCAL_ECM_PROPS="${_SRC_FOLDER}/ccx-ai-services-metadata/data/ECMPopulation.properties"
    _BACKUP_ORIG_CONTENT="${_SRC_FOLDER}/ccx-ai-services-metadata/data/ECMPopulation.properties.original"
    cp ${_SRC_FOLDER}/ccx-ai-services-metadata/data/ECMPopulation.properties "${_BACKUP_ORIG_CONTENT}"

    IFS=","
    _OBJECT_STORES=()
    read -a _OBJECT_STORES <<< "${CP4BA_INST_CCXAI_OBJECTSTORES}"
    unset IFS
    # loop for OS names
    for _OBJSTORE_NAME in ${_OBJECT_STORES[@]}; 
    do 
      # _STORAGE_POLICY_NAME="Default Database Storage Policy" # if CONTENT
      _STORAGE_POLICY_NAME="Default ASA Storage Policy"

      log_info "Create metadata into '${_CLR_YELLOW}${_OBJSTORE_NAME}${_CLR_GREEN}' object store"

      # update ECMPopulation.properties
      cat ${_BACKUP_ORIG_CONTENT} \
        | sed 's#http://<server>/wsi/FNCEWS40MTOM/#'${_SERVICE_NAME}'#g' \
        | sed 's#https://<server>/wsi/FNCEWS40MTOM/#'${_SERVICE_NAME}'#g' \
        | sed 's/psi.UserName=/psi.UserName='${CP4BA_INST_PAKBA_ADMIN_USER}'/g' \
        | sed 's/psi.Password=/psi.Password='${CP4BA_INST_PAKBA_ADMIN_PWD}'/g' \
        | sed 's/psi.ObjectStoreName=/psi.ObjectStoreName='${_OBJSTORE_NAME}'/g' \
        | sed 's/psi.DomainName=/psi.DomainName='${_DOMAIN_NAME}'/g' \
        | sed 's#rs.CP.javascriptFile=./data/RsChangePreprocessor.js#rs.CP.javascriptFile=/tmp/ccx-ai-services-metadata/data/RsChangePreprocessor.js#g' \
        | sed 's/pop.ExistingStoragePolicyName=/pop.ExistingStoragePolicyName=Default ASA Storage Policy/g' \
        > "${_TMP_LOCAL_ECM_PROPS}"

      # copy metadata folder into pod
      oc cp "${_TMP_LOCAL_ECM_PROPS}" -n ${CP4BA_INST_NAMESPACE} ${_CPE_POD_NAME}:/tmp/ccx-ai-services-metadata/data/ECMPopulation.properties 2>/dev/null 1>/dev/null

      # exec metadata script
      oc rsh -n ${CP4BA_INST_NAMESPACE} ${_CPE_POD_NAME} /tmp/ccx-ai-services-metadata/run-config.sh 2>/dev/null 1>/dev/null
      
      # restore original .properties
      cp "${_BACKUP_ORIG_CONTENT}" "${_TMP_LOCAL_ECM_PROPS}"

    done

    # delete metadata from pod
    if [[ "${CP4BA_INST_CCXAI_INSTALL_PACKAGE_REMOVE_FROM_POD_AFTER_CONFIG}" = "true" ]]; then
      log_info "Remove package and logs from pod '${_CLR_YELLOW}${_CPE_POD_NAME}${_CLR_GREEN}'"

      oc rsh -n ${CP4BA_INST_NAMESPACE} ${_CPE_POD_NAME} rm -fr /tmp/ccx-ai-services-metadata 2>/dev/null 1>/dev/null
    fi
    # remove backup from local f.s.
    rm "${_BACKUP_ORIG_CONTENT}"

    # remove script from local f.s.
    rm ${_SRC_FOLDER}/run-config.sh    

  else
    log_error "Cannot find any CPE pod."
    exit 1
  fi

  return 0
}

#-----------------------------------------------------------------
cacmsAIServicesPluginCopyToNAVPod() {
  log_info "Copy plugin to ICN pod"

  _waitDeploymentReady "${CP4BA_INST_CR_NAME}-navigator-deploy"

  _JAR_FILE="${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}/genaiAgentPlugin.jar"
  if [[ ! -f "${_JAR_FILE}" ]]; then
    log_error "Cannot find jar file '${_JAR_FILE}'"
    exit 1
  fi

  _JAR_FILE2="${CP4BA_INST_CCXAI_INSTALL_PACKAGE_EXTRACT_FOLDER_FULLPATH}/NavigatorFiles/genaiPlugin.jar"
  if [[ ! -f "${_JAR_FILE2}" ]]; then
    log_error "Cannot find jar file '${_JAR_FILE2}'"
    exit 1
  fi

  # search navigator pod
  _NAV_POD_NAME=$(oc get pod -n ${CP4BA_INST_NAMESPACE} | grep "${CP4BA_INST_CR_NAME}-navigator-deploy-" | head -n 1 | awk '{print $1}')
  if [[ ! -z "${_NAV_POD_NAME}" ]]; then

    log_info "Working on ICN pod '${_CLR_YELLOW}${_NAV_POD_NAME}${_CLR_GREEN}' at '${_CLR_YELLOW}/opt/ibm/plugins${_CLR_GREEN}'"

    # copy the local file to /opt/ibm/plugins/genaiAgentPlugin.jar in the ICN pod
    oc cp "${_JAR_FILE}" -n ${CP4BA_INST_NAMESPACE} ${_NAV_POD_NAME}:/opt/ibm/plugins/genaiAgentPlugin.jar 2>/dev/null 1>/dev/null

    # copy the local file to /opt/ibm/plugins/genaiPlugin.jar in the ICN pod
    oc cp "${_JAR_FILE2}" -n ${CP4BA_INST_NAMESPACE} ${_NAV_POD_NAME}:/opt/ibm/plugins/genaiPlugin.jar 2>/dev/null 1>/dev/null

  fi
  return 0
}

#-----------------------------------------------------------------
configureGenAIAgentPlugin() {
  url="$1"

  _DATA='{
      "id": "GenAIAgentPlugin",
      "pluginJar": {
        "filePath": "/opt/ibm/plugins/genaiAgentPlugin.jar",
        "validateChecksum": false
      },
      "orderIndex": 1,
      "configuration": "{\"serverUrl\":\"https://cpd-'${CP4BA_INST_NAMESPACE}'.apps.'${_CLUSTER_DOMAIN}'/reasoningservice/\"}"
    }'
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")

  # There may be a bug, in case of error the response payload is not well-formed JSON
  #echo $RESPONSE

  if [[ "${RESPONSE}" == *\"status\":409* ]]; then
    log_warning "Plugin 'GenAIAgentPlugin' already installed"
  else
    if [[ "${RESPONSE}" == *\"status\"* ]]; then
      log_error "Plugin 'GenAIAgentPlugin' not installed, error:"
      log_error "${RESPONSE}"
    else
      _P_ID=$(echo $RESPONSE | jq .plugin.id 2>/dev/null | sed 's/"//g')
      _P_NAME=$(echo $RESPONSE | jq .plugin.name 2>/dev/null | sed 's/"//g')
      _P_VER=$(echo $RESPONSE | jq .plugin.version 2>/dev/null | sed 's/"//g')

      if [[ ! -z "${_P_ID}" && ! -z "${_P_NAME}" && ! -z "${_P_VER}" ]]; then
        log_info "Plugin '${_CLR_YELLOW}$_P_ID${_CLR_GREEN}' / '${_CLR_YELLOW}$_P_NAME${_CLR_GREEN}' / '${_CLR_YELLOW}$_P_VER${_CLR_GREEN}' installed and configured"        
      else
        log_error "Unknown error"
        echo $RESPONSE
      fi
    fi
  fi

}

#-----------------------------------------------------------------
configureGenAIPlugin() {
  url="$1"

  _DATA='{
      "id": "GenAIPlugin",
      "pluginJar": {
        "filePath": "/opt/ibm/plugins/genaiPlugin.jar",
        "validateChecksum": false
      },
      "orderIndex": 1,
      "configuration": "{\"desktopSuggestions\":[]}"
    }'
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")

  # There may be a bug, in case of error the response payload is not well-formed JSON
  #echo $RESPONSE

  if [[ "${RESPONSE}" == *\"status\":409* ]]; then
    log_warning "Plugin 'GenAIPlugin' already installed"
  else
    if [[ "${RESPONSE}" == *\"status\"* ]]; then
      log_error "Plugin 'GenAIPlugin' not installed, error:"
      log_error "${RESPONSE}"
    else
      _P_ID=$(echo $RESPONSE | jq .plugin.id 2>/dev/null | sed 's/"//g')
      _P_NAME=$(echo $RESPONSE | jq .plugin.name 2>/dev/null | sed 's/"//g')
      _P_VER=$(echo $RESPONSE | jq .plugin.version 2>/dev/null | sed 's/"//g')

      if [[ ! -z "${_P_ID}" && ! -z "${_P_NAME}" && ! -z "${_P_VER}" ]]; then
        log_info "Plugin '${_CLR_YELLOW}$_P_ID${_CLR_GREEN}' / '${_CLR_YELLOW}$_P_NAME${_CLR_GREEN}' / '${_CLR_YELLOW}$_P_VER${_CLR_GREEN}' installed and configured"        
      else
        log_error "Unknown error"
        echo $RESPONSE
      fi
    fi
  fi
}

#-----------------------------------------------------------------
cacmsConfigureContentAssistantGuiArtifacts() {
  log_info "Configure Content Assistant GUI Menu"

  _COOKIES="${_INST_TMP_FOLDER}/icn-cookie-$USER-$RANDOM.cks"

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/jaxrs/logon"
  RESPONSE=$(curl --cookie-jar ${_COOKIES} -sk -H "Authorization: Bearer ${ZEN_TK}" \
              -H 'auth-token-realm: InternalIamRealm' -H 'Content-Type: application/x-www-form-urlencoded' \
              -d "desktop=admin" -X POST "${url}")
  _LOGON_DATA=${RESPONSE:4}
  _SEC_TK=$(echo ${_LOGON_DATA} | jq .security_token | sed 's/"//g')

  #-----------------------------------
  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/jaxrs/admin/configuration?action=multiple&id=GenAICompareContentListToolbar&configuration=MenuConfig&application=navigator&securityTopic=menus.menus&userid=${CP4BA_INST_PAKBA_ADMIN_USER}&login_desktop=admin&desktop=admin"
  _JSON_POST_DATA='json_post=[
    {
      "action":"add",
      "configuration":"MenuConfig",
      "id":"GenAICompareContentListToolbar",
      "data":{
        "name":"GenAI Compare Content List Toolbar",
        "description":"Content List Toolbar with GenAI Compare",
        "type":"ContentListToolbar",
        "items":["RefreshGrid","Import","CreateFolder","DefaultNew","Separator","CompareAction"]
      },
      "update_list_configuration":"ApplicationConfig",
      "update_list_id":"navigator",
      "update_list_type":"menus"
    }
  ]'

  RESPONSE=$(curl -b ${_COOKIES} -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'auth-token-realm: InternalIamRealm' -H 'security_token: '${_SEC_TK} -H 'Connection: keep-alive' -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "${_JSON_POST_DATA}" \
  -X POST "${url}")

  RESPONSE=$(echo "${RESPONSE:4}")
  _ERRORS=$(echo "${RESPONSE}" | jq .errors | sed 's/^null//g')
  if [[ ! -z "${_ERRORS}" ]]; then
    _ERR_NUM=$(echo "${_ERRORS}" | jq .[0].number | sed 's/"//g')
    _ERR_TEXT=$(echo "${_ERRORS}" | jq .[0].text | sed 's/"//g')
    log_error "Cannot configure Navigator, error '${_ERR_NUM}' ${_ERR_TEXT}"
    echo ${RESPONSE} | jq .
  fi

  #-----------------------------------
  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/jaxrs/admin/configuration?action=multiple&id=GenAICompareSearchResultsToolbar&configuration=MenuConfig&application=navigator&securityTopic=menus.menus&userid=${CP4BA_INST_PAKBA_ADMIN_USER}&login_desktop=admin&desktop=admin"
  _JSON_POST_DATA='json_post=[
    {
      "action": "add",
      "configuration": "MenuConfig",
      "id": "GenAICompareSearchResultsToolbar",
      "data": {
          "name": "GenAI Compare Search Results Toolbar",
          "description": "Search Results Toolbar with GenAI Compare",
          "type": "SearchResultsToolbar",
          "items": [
              "RefreshGrid",
              "Import",
              "ODImport",
              "CreateFolder",
              "DefaultNew",
              "Separator",
              "ExportAll",
              "CompareAction"
          ]
      },
      "update_list_configuration": "ApplicationConfig",
      "update_list_id": "navigator",
      "update_list_type": "menus"
    }
  ]'

  RESPONSE=$(curl -b ${_COOKIES} -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'auth-token-realm: InternalIamRealm' -H 'security_token: '${_SEC_TK} -H 'Connection: keep-alive' -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "${_JSON_POST_DATA}" \
  -X POST "${url}")

  RESPONSE=$(echo "${RESPONSE:4}")
  _ERRORS=$(echo "${RESPONSE}" | jq .errors | sed 's/^null//g')
  if [[ ! -z "${_ERRORS}" ]]; then
    _ERR_NUM=$(echo "${_ERRORS}" | jq .[0].number | sed 's/"//g')
    _ERR_TEXT=$(echo "${_ERRORS}" | jq .[0].text | sed 's/"//g')
    log_error "Cannot configure Navigator, error '${_ERR_NUM}' ${_ERR_TEXT}"
    echo ${RESPONSE} | jq .
  fi

  #-----------------------------------
  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/jaxrs/admin/configuration?action=multiple&id=GenAIItemContextMenu&configuration=MenuConfig&application=navigator&securityTopic=menus.menus&userid=${CP4BA_INST_PAKBA_ADMIN_USER}&login_desktop=admin&desktop=admin"
  _JSON_POST_DATA='json_post=[
    {
      "action": "add",
      "configuration": "MenuConfig",
      "id": "GenAIItemContextMenu",
      "data": {
          "name": "GenAI Document Context Menu",
          "description": "Document Context Menu with View Versions",
          "type": "ItemContextMenu",
          "items": [
              "View",
              "Preview",
              "ViewVersionsAction",
              "MergeSplit",
              "ViewFullReport",
              "Edit",
              "DefaultEdit",
              "DefaultCopy",
              "ViewChildDocuments",
              "ViewAnnotation",
              "DefaultDownload",
              "AddToFavorites",
              "DeleteFavorite",
              "Export",
              "EnableSync",
              "DisableSync",
              "DeleteItem",
              "Separator",
              "DefaultCheckOut",
              "CheckIn",
              "Unlock",
              "Separator",
              "DefaultBox",
              "DefaultLink",
              "DefaultSendEmail",
              "DefaultVersion",
              "DefaultFolderActions",
              "DefaultPrint",
              "DefaultWorkflow",
              "DefaultHolds"
          ]
      },
      "update_list_configuration": "ApplicationConfig",
      "update_list_id": "navigator",
      "update_list_type": "menus"
    }
  ]'

  RESPONSE=$(curl -b ${_COOKIES} -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'auth-token-realm: InternalIamRealm' -H 'security_token: '${_SEC_TK} -H 'Connection: keep-alive' -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "${_JSON_POST_DATA}" \
  -X POST "${url}")

  RESPONSE=$(echo "${RESPONSE:4}")
  _ERRORS=$(echo "${RESPONSE}" | jq .errors | sed 's/^null//g')
  if [[ ! -z "${_ERRORS}" ]]; then
    _ERR_NUM=$(echo "${_ERRORS}" | jq .[0].number | sed 's/"//g')
    _ERR_TEXT=$(echo "${_ERRORS}" | jq .[0].text | sed 's/"//g')
    log_error "Cannot configure Navigator, error '${_ERR_NUM}' ${_ERR_TEXT}"
    echo ${RESPONSE} | jq .
  fi

  #-----------------------------------
  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/jaxrs/admin/configuration?action=multiple&id=GenAIFavoriteItemContextMenu&configuration=MenuConfig&application=navigator&securityTopic=menus.menus&userid=${CP4BA_INST_PAKBA_ADMIN_USER}&login_desktop=admin&desktop=admin"
  _JSON_POST_DATA='json_post=[
    {
      "action": "add",
      "configuration": "MenuConfig",
      "id": "GenAIFavoriteItemContextMenu",
      "data": {
          "name": "GenAI Favorite Context Menu",
          "description": "Favorite Context Menu with View Versions",
          "type": "FavoriteItemContextMenu",
          "items": [
            "View",
            "Preview",
            "ViewVersionsAction",
            "MergeSplit",
            "Edit",
            "DefaultEdit",
            "DefaultCopy",
            "ViewChildDocuments",
            "ViewAnnotation",
            "DefaultDownload",
            "RenameFavorite",
            "DeleteFavorite",
            "EnableSync",
            "DisableSync",
            "DeleteItem",
            "Separator",
            "DefaultCheckOut",
            "CheckIn",
            "Unlock",
            "Separator",
            "DefaultBox",
            "DefaultLink",
            "DefaultSendEmail",
            "DefaultVersion",
            "DefaultFolderActions",
            "DefaultPrint",
            "DefaultWorkflow",
            "DefaultHolds"
            ]
      },
      "update_list_configuration": "ApplicationConfig",
      "update_list_id": "navigator",
      "update_list_type": "menus"
    }
  ]'

  RESPONSE=$(curl -b ${_COOKIES} -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'auth-token-realm: InternalIamRealm' -H 'security_token: '${_SEC_TK} -H 'Connection: keep-alive' -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "${_JSON_POST_DATA}" \
  -X POST "${url}")

  RESPONSE=$(echo "${RESPONSE:4}")
  _ERRORS=$(echo "${RESPONSE}" | jq .errors | sed 's/^null//g')
  if [[ ! -z "${_ERRORS}" ]]; then
    _ERR_NUM=$(echo "${_ERRORS}" | jq .[0].number | sed 's/"//g')
    _ERR_TEXT=$(echo "${_ERRORS}" | jq .[0].text | sed 's/"//g')
    log_error "Cannot configure Navigator, error '${_ERR_NUM}' ${_ERR_TEXT}"
    echo ${RESPONSE} | jq .
  fi

  if [[ -f "${_COOKIES}" ]]; then
    rm "${_COOKIES}"
  fi

  return 0
}

#-----------------------------------------------------------------
cacmsAssociateMenusToDesktop() {
  log_info "Configure Content Assistant menus for Desktops"

  _COOKIES="${_INST_TMP_FOLDER}/icn-cookie-$USER-$RANDOM.cks"

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/jaxrs/logon"
  RESPONSE=$(curl --cookie-jar ${_COOKIES} -sk -H "Authorization: Bearer ${ZEN_TK}" \
              -H 'auth-token-realm: InternalIamRealm' -H 'Content-Type: application/x-www-form-urlencoded' \
              -d "desktop=admin" -X POST "${url}")
  _LOGON_DATA=${RESPONSE:4}
  _SEC_TK=$(echo ${_LOGON_DATA} | jq .security_token | sed 's/"//g')

  # loop desktops
  _DESKTOP_NAMES=()
  IFS="," read -a _DESKTOP_NAMES <<< "${CP4BA_INST_CCXAI_NAVIGATOR_DESKTOPS}"
  unset IFS

  for _DNAME in ${_DESKTOP_NAMES[@]}; 
  do 
    log_info "Set GenAI menus for desktop '${_CLR_YELLOW}${_DNAME}${_CLR_GREEN}'"

    url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/jaxrs/admin/configuration?action=update&configuration=DesktopConfig&id=${_DNAME}&application=navigator&login_desktop=admin"

  _JSON_POST_DATA='json_post={
      "ContentListToolbar":"GenAICompareContentListToolbar",
      "SearchResultsToolbar":"GenAICompareSearchResultsToolbar",
      "ItemContextMenu":"GenAIItemContextMenu",
      "FavoriteItemContextMenu":"GenAIFavoriteItemContextMenu"
    }'

  RESPONSE=$(curl -b ${_COOKIES} -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'auth-token-realm: InternalIamRealm' -H 'security_token: '${_SEC_TK} -H 'Connection: keep-alive' -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "${_JSON_POST_DATA}" \
  -X POST "${url}")

  RESPONSE=$(echo "${RESPONSE:4}")
  _ERRORS=$(echo "${RESPONSE}" | jq .errors | sed 's/^null//g')
  if [[ ! -z "${_ERRORS}" ]]; then
    _ERR_NUM=$(echo "${_ERRORS}" | jq .[0].number | sed 's/"//g')
    _ERR_TEXT=$(echo "${_ERRORS}" | jq .[0].text | sed 's/"//g')
    log_error "Cannot configure Navigator, error '${_ERR_NUM}' ${_ERR_TEXT}"
    echo ${RESPONSE} | jq .
  fi

  done

  if [[ -f "${_COOKIES}" ]]; then
    rm "${_COOKIES}"
  fi

  return 0
}

#-----------------------------------------------------------------
cacmsConfigureNavigator() {
  log_info "Configure plugin for Navigator"

  _waitDeploymentReady "${CP4BA_INST_CR_NAME}-navigator-deploy"

  # give more time to Navigator to complete internal setup for subsequent API calls
  sleep 30

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/admin/v1/plugins"
  configureGenAIAgentPlugin "${url}"
  configureGenAIPlugin "${url}"

  # configure navigator desktops
  cacmsConfigureNavDesktops

  # configure menus
  cacmsConfigureContentAssistantGuiArtifacts

  # configure desktop menus
  cacmsAssociateMenusToDesktop
  
  _restartAndWaitDeployment "${CP4BA_INST_CR_NAME}-navigator-deploy"

  # give more time to Navigator to complete internal setup for subsequent API calls
  sleep 30

  return 0
}

#-----------------------------------------------------------------
updateDesktopLayoutForGenaiAgentRepositorySearch() {
  _DNAME=$1
  log_info "Configure GenAI repo search layout for desktop '${_CLR_YELLOW}${_DNAME}${_CLR_GREEN}'"

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/admin/v1/desktops/${_DNAME}"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' -X GET "${url}")

  _ERR_CODE=$(echo $RESPONSE | jq .code | sed 's/"//g' | sed 's/null//g')
  _ERR_STATUS=$(echo $RESPONSE | jq .status | sed 's/null//g')

  if [[ -z "${_ERR_CODE}" && -z "${_ERR_STATUS}" ]]; then

    _GENAI_REPOSEARCH=$(echo $RESPONSE | jq '.desktop.layoutConfig.features[] | select(.id=="genaiAgentRepositorySearch")')
    if [[ -z "${_GENAI_REPOSEARCH}" ]]; then

      _DESK_DEF_REPO_ID=$(echo $RESPONSE | jq .desktop.defaultRepositoryId | sed 's/"//g')

  # ??? verify original repositoryIds
      _LAYOUT_FEATURES_UPDATED=$(echo $RESPONSE | jq '.desktop.layoutConfig.features += [ {
              "id": "genaiAgentRepositorySearch",
              "repositoryIds": ["'${_DESK_DEF_REPO_ID}'"],
              "defaultRepositoryId": "'${_DESK_DEF_REPO_ID}'" }]')

      _LAYOUT_FEATURES_NORMALIZED=$(echo $_LAYOUT_FEATURES_UPDATED | sed 's/EXPANDED_ON_SELECT/expandedOnSelect/g' \
                                      | sed 's/DETAILS/details/g' \
                                      | sed 's/MAGAZINE/magazine/g' \
                                      | sed 's/FILMSTRIP/filmstrip/g')

      _UPDATED_LAYOUT_CONFIG_SECTION=$(echo $_LAYOUT_FEATURES_NORMALIZED | jq '.desktop.layoutConfig')

      _DATA='{
            "layoutConfig": '${_UPDATED_LAYOUT_CONFIG_SECTION}'
          }'

      url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/admin/v1/desktops/${_DNAME}"

      RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' -H 'Content-Type: application/json' -d "$_DATA" -X PUT "${url}")

      _ERR_MESSAGE=$(echo $RESPONSE | jq .message | sed 's/"//g' | sed 's/null//g')
      _ERR_STATUS=$(echo $RESPONSE | jq .status | sed 's/null//g')

      if [[ ! -z "${_ERR_CODE}" || ! -z "${_ERR_STATUS}" ]]; then
        log_error "Cannot update desktop layout '${_DNAME}', error ${_ERR_STATUS} / ${_ERR_MESSAGE}"
        echo $RESPONSE | jq .
        echo "Sent payload: $_DATA"
      fi
    fi
  else
    log_warning "Desktop '${_DNAME}' not found."
  fi

  #--------------------
  # to be optimized
  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/admin/v1/desktops/${_DNAME}"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' -X GET "${url}")

  _ERR_CODE=$(echo $RESPONSE | jq .code | sed 's/"//g' | sed 's/null//g')
  _ERR_STATUS=$(echo $RESPONSE | jq .status | sed 's/null//g')

  if [[ -z "${_ERR_CODE}" && -z "${_ERR_STATUS}" ]]; then

    _GENAI_REPOSEARCH=$(echo $RESPONSE | jq '.desktop.layoutConfig.features[] | select(.id=="genaiRepositorySearch")')
    if [[ -z "${_GENAI_REPOSEARCH}" ]]; then

      _DESK_DEF_REPO_ID=$(echo $RESPONSE | jq .desktop.defaultRepositoryId | sed 's/"//g')

  # ??? verify original repositoryIds
      _LAYOUT_FEATURES_UPDATED=$(echo $RESPONSE | jq '.desktop.layoutConfig.features += [ {
              "id": "genaiRepositorySearch",
              "repositoryIds": ["'${_DESK_DEF_REPO_ID}'"],
              "defaultRepositoryId": "'${_DESK_DEF_REPO_ID}'" }]')

      _LAYOUT_FEATURES_NORMALIZED=$(echo $_LAYOUT_FEATURES_UPDATED | sed 's/EXPANDED_ON_SELECT/expandedOnSelect/g' \
                                      | sed 's/DETAILS/details/g' \
                                      | sed 's/MAGAZINE/magazine/g' \
                                      | sed 's/FILMSTRIP/filmstrip/g')

      _UPDATED_LAYOUT_CONFIG_SECTION=$(echo $_LAYOUT_FEATURES_NORMALIZED | jq '.desktop.layoutConfig')
      _DATA='{
            "layoutConfig": '${_UPDATED_LAYOUT_CONFIG_SECTION}'
          }'

      url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/admin/v1/desktops/${_DNAME}"

      RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' -H 'Content-Type: application/json' -d "$_DATA" -X PUT "${url}")

      _ERR_MESSAGE=$(echo $RESPONSE | jq .message | sed 's/"//g' | sed 's/null//g')
      _ERR_STATUS=$(echo $RESPONSE | jq .status | sed 's/null//g')

      if [[ ! -z "${_ERR_CODE}" || ! -z "${_ERR_STATUS}" ]]; then
        log_error "Cannot update desktop layout '${_DNAME}', error ${_ERR_STATUS} / ${_ERR_MESSAGE}"
        echo $RESPONSE | jq .
      fi
    fi
  else
    log_warning "Desktop '${_DNAME}' not found."
  fi

  return 0
}

#-----------------------------------------------------------------
cacmsConfigureNavDesktops() {

  log_info "Configure desktops for Navigator"

  _DESKTOP_NAMES=()
  IFS="," read -a _DESKTOP_NAMES <<< "${CP4BA_INST_CCXAI_NAVIGATOR_DESKTOPS}"
  unset IFS

  for _DNAME in ${_DESKTOP_NAMES[@]}; 
  do 

    log_info "Configuring desktop '${_CLR_YELLOW}${_DNAME}'${_CLR_GREEN}"

    url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/admin/v1/desktops/${_DNAME}"
    RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' -X GET "${url}")

    _ERR_CODE=$(echo $RESPONSE | jq .code | sed 's/"//g' | sed 's/null//g')
    _ERR_STATUS=$(echo $RESPONSE | jq .status | sed 's/null//g')

    if [[ -z "${_ERR_CODE}" && -z "${_ERR_STATUS}" ]]; then

      #--------------------------------------------------------
      # check GenAIAgentPlugin in 'enabledPluginIds'
      _IDX=$(echo $RESPONSE | jq .desktop.generalConfig.pluginOptions | jq '.enabledPluginIds | index("GenAIAgentPlugin")' |sed 's/null//g')

      if [[ -z "${_IDX}" ]]; then

        log_info "Enable GenAIAgentPlugin for desktop '${_CLR_YELLOW}${_DNAME}${_CLR_GREEN}'"

        # if [[ "${_DNAME}" = "baw" ]]; then
        #   # workaround, remove plugins because strange error during update
        #   _TMP_JSON=$(echo $RESPONSE | jq .desktop.generalConfig.pluginOptions | jq 'del(.enabledPluginIds[] | select(. == "CPEAppletsPlugin"))' | jq 'del(.enabledPluginIds[] | select(. == "CaseAccelerator"))' | jq 'del(.enabledPluginIds[] | select(. == "XTPlugin"))')
        # fi

        # add "GenAIAgentPlugin"
        _PLUG_OPTS=$(echo $RESPONSE | jq .desktop.generalConfig.pluginOptions)
        _GEN_CFG=$(echo $_PLUG_OPTS | jq '.enabledPluginIds += [ "GenAIAgentPlugin" ]')
        _DATA='{
            "generalConfig": {
              "pluginOptions": '$_GEN_CFG'
            }
          }'

        # disable all plugins
        _DATA=$(echo ${_DATA} | jq '.generalConfig.pluginOptions.enableAllPlugins=false' | jq .)

        url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/admin/v1/desktops/${_DNAME}"

        RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' -H 'Content-Type: application/json' -d "$_DATA" -X PUT "${url}")

        _ERR_MESSAGE=$(echo $RESPONSE | jq .message | sed 's/"//g' | sed 's/null//g')
        _ERR_STATUS=$(echo $RESPONSE | jq .status | sed 's/null//g')

        if [[ ! -z "${_ERR_MESSAGE}" || ! -z "${_ERR_STATUS}" ]]; then
          log_error "Cannot update desktop '${_DNAME}', error ${_ERR_STATUS} / ${_ERR_MESSAGE}"
          echo $RESPONSE | jq .
        fi

      else
        log_warning "GenAIAgentPlugin already enabled for desktop '${_CLR_YELLOW}${_DNAME}${_CLR_GREEN}'"
      fi

      updateDesktopLayoutForGenaiAgentRepositorySearch "${_DNAME}"

    else
      log_warning "Desktop '${_DNAME}' not found."
    fi

  #------------------------
  # to be optimized
    url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/admin/v1/desktops/${_DNAME}"
    RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' -X GET "${url}")

    _ERR_CODE=$(echo $RESPONSE | jq .code | sed 's/"//g' | sed 's/null//g')
    _ERR_STATUS=$(echo $RESPONSE | jq .status | sed 's/null//g')

    if [[ -z "${_ERR_CODE}" && -z "${_ERR_STATUS}" ]]; then

      #--------------------------------------------------------
      # check GenAIPlugin in 'enabledPluginIds'
      _IDX=$(echo $RESPONSE | jq .desktop.generalConfig.pluginOptions | jq '.enabledPluginIds | index("GenAIPlugin")' |sed 's/null//g')

      if [[ -z "${_IDX}" ]]; then

        log_info "Enable GenAIPlugin for desktop '${_CLR_YELLOW}${_DNAME}${_CLR_GREEN}'"

        # if [[ "${_DNAME}" = "baw" ]]; then
        #   # workaround, remove plugins because strange error during update
        #   _TMP_JSON=$(echo $RESPONSE | jq .desktop.generalConfig.pluginOptions | jq 'del(.enabledPluginIds[] | select(. == "CPEAppletsPlugin"))' | jq 'del(.enabledPluginIds[] | select(. == "CaseAccelerator"))' | jq 'del(.enabledPluginIds[] | select(. == "XTPlugin"))')
        # fi

        # add "GenAIPlugin"
        _PLUG_OPTS=$(echo $RESPONSE | jq .desktop.generalConfig.pluginOptions)
        _GEN_CFG=$(echo $_PLUG_OPTS | jq '.enabledPluginIds += [ "GenAIPlugin" ]')
        _DATA='{
            "generalConfig": {
              "pluginOptions": '$_GEN_CFG'
            }
          }'

        # disable all plugins
        _DATA=$(echo ${_DATA} | jq '.generalConfig.pluginOptions.enableAllPlugins=false' | jq .)

        url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/icn/navigator/admin/v1/desktops/${_DNAME}"

        RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' -H 'Content-Type: application/json' -d "$_DATA" -X PUT "${url}")

        _ERR_MESSAGE=$(echo $RESPONSE | jq .message | sed 's/"//g' | sed 's/null//g')
        _ERR_STATUS=$(echo $RESPONSE | jq .status | sed 's/null//g')

        if [[ ! -z "${_ERR_CODE}" || ! -z "${_ERR_STATUS}" ]]; then
          log_error "Cannot update desktop '${_DNAME}', error ${_ERR_STATUS} / ${_ERR_MESSAGE}"
          echo $RESPONSE | jq .
          echo "Sent payload: $_DATA"
        fi

      else
        log_warning "GenAIPlugin already enabled for desktop '${_CLR_YELLOW}${_DNAME}${_CLR_GREEN}'"
      fi

      updateDesktopLayoutForGenaiAgentRepositorySearch "${_DNAME}"

    else
      log_warning "Desktop '${_DNAME}' not found."
    fi


  # end loop on desktops
  done

  return 0
}

#-----------------------------------------------------------------
cacmsAIServicesSetupMetadataPluginDesktops() {
  
  # unzip packages
  cacmsExtractPackages

  # configure metadata into CPE pod
  cacmsAIServicesMetadataCopyToCPEPod

  # copy plugin into Navigator pod
  cacmsAIServicesPluginCopyToNAVPod

  # configure Navigator pod
  cacmsConfigureNavigator

  # remove temp folder
  cacmsRemovePackage

  return 0
}


#-----------------------------------------------------------------
cacmsActivateContentAssistantGenAI() {

  # loop objectstores
  IFS=","
  _OBJECT_STORES=()
  read -a _OBJECT_STORES <<< "${CP4BA_INST_CCXAI_OBJECTSTORES}"
  unset IFS
  # loop for OS names
  for _OS_NAME in ${_OBJECT_STORES[@]}; 
  do 
    log_info "Activating GenAI plugin for objectstore '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}'"

    _OS_ID=$(graphQlGetObjectStoreIdByName "${_OS_NAME}")
    if [[ ! -z "${_OS_ID}" ]]; then

      # activate genai
      graphQlEnableGenAI "${_OS_NAME}" "${_OS_ID}"
      if [[ $? -eq 0 ]]; then
        _OBJ_DOCUMENT_CLASS=$(graphQlQueryDocumentClass "${_OS_ID}" "Document")
        _OBJ_DOCUMENT_CLASS_ID=$(echo "$_OBJ_DOCUMENT_CLASS" | jq .data.classDescription.id | sed 's/"//g' | sed 's/null//g')

        if [[ ! -z "${_OBJ_DOCUMENT_CLASS_ID}" ]]; then

          # create vector indexing subscription
          graphQlEnableVectorIndexingSubs "${_OS_NAME}" "${_OS_ID}" "${_OBJ_DOCUMENT_CLASS_ID}" "Document"

          # create summarization subscription
          graphQlEnableSummarizationSubs "${_OS_NAME}" "${_OS_ID}" "${_OBJ_DOCUMENT_CLASS_ID}" "Document"
        else
          log_error "Cannot find Document class id, vector indexing and summarization subscription skipped"
        fi
      fi
    else
      log_error "Cannot obtain 'id', GenAI configuration not completed for objectstore '${_OS_NAME}'"
    fi
  done
  return 0
}

#-----------------------------------------------------------------
cacmsFindExistingEnhPermTextExtraction() {
  _OS_ID=$1  
  _DATA='{
    "query": "{
      repositoryObjects(repositoryIdentifier: \"'${_OS_ID}'\", from: \"TxeEnhancedExtractionSettings\") {
        independentObjects {
          objectReference {
            identifier
          }
        }
      }
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")

  _ERRORS=$(echo $RESPONSE | jq .errors)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then
    _INDIP_OBJECTS=$(echo $RESPONSE | jq .data.repositoryObjects.independentObjects )
  fi

  echo $_INDIP_OBJECTS
}

#-----------------------------------------------------------------
cacmsEnableEnhancedPermanentTextExtraction() {
  _OS_ID=$1
  _OS_NAME=$2
  _CLASS_NAME=$3

  log_info "Enabling enhanced extraction settings on '${_CLR_YELLOW}${_CLASS_NAME}${_CLR_GREEN}' in objectstore '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}'"

  _DATA='{
    "query": "mutation {
      changeObject(
        repositoryIdentifier: \"'${_OS_ID}'\"
        properties: [
          {DisplayName:\"Enhanced Extraction Settings\"}
        ]
        objectProperties: [
          {
            identifier:\"TxeExtractionClass\"
            objectReferenceValue:{
              identifier: \"'${_CLASS_NAME}'\"
            }
          }
        ]
        actions: [
          {
            type:CREATE
            subCreateAction: {
              classId: \"TxeEnhancedExtractionSettings\"
            }
          }
        ]
      )
      {
        className
        objectReference {
          identifier
        }
      }
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")

  _ERRORS=$(echo $RESPONSE | jq .errors)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then
    return 0
  else
    log_error "Cannot enable enhanced extraction settings on '${_CLASS_NAME}' in objectstore '${_OS_NAME}'"
    return 1
  fi
}

#-----------------------------------------------------------------
cacmsEnableWatsonxExtractionAction() {
  _OS_ID=$1
  _OS_NAME=$2

  log_info "Enabling watsonx extraction action on '${_CLR_YELLOW}${_CLASS_NAME}${_CLR_GREEN}' in objectstore '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}'"

  # convert to hex string
  _API_KEY_HEX=$(echo -n ${CP4BA_INST_CCXAI_API_KEY} | od -An -t x1 | tr -d ' \n')

  _COS_APIKEY="${_API_KEY_HEX}" 
  _COS_CONN_GUID="${CP4BA_INST_CCXAI_COS_BUCKET_CONN_ID}"  
  _COS_URL="${CP4BA_INST_CCXAI_COS_BUCKET_URL}"
  _GENAI_URL="${CP4BA_INST_CCXAI_PROVIDER_TEXT_EXTRACTION_URL}"
  _GENAI_APIKEY="${_API_KEY_HEX}"
  _GENAI_SPACE_ID="${CP4BA_INST_CCXAI_SPACE_ID}"

  _DATA='{
    "query": "mutation {
      changeObject(
        repositoryIdentifier: \"'${_OS_ID}'\"
        classIdentifier: \"TxeWatsonxExtractionAction\"
        identifier: \"{2ABF31AC-E82A-4BF6-92DE-01C1D31C4476}\"
        properties: [
          {IsEnabled: true},
          {TxeICOSApiKey: \"'${_COS_APIKEY}'\"},
          {TxeICOSConnectionGuid: \"'${_COS_CONN_GUID}'\"},
          {TxeICOSUrl: \"'${_COS_URL}'\"},
          {TxeWatsonDesiredMetadataTypes: [\"kvps\",\"tables\",\"markdown\"]},
          {TxeWatsonOcrMode: \"enabled\"},
          {TxeWatsonServiceUrl: \"'${_GENAI_URL}'\"},
          {TxeWatsonxApiKey: \"'${_GENAI_APIKEY}'\"},
          {TxeWatsonxSpaceGuid: \"'${_GENAI_SPACE_ID}'\"}
        ]
        actions: [
          {
            type:UPDATE
          }
        ]
      )
      {
        className
        objectReference {
          identifier
        }
      }
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")

  _ERRORS=$(echo $RESPONSE | jq .errors 2>/dev/null)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then
    return 0
  else
    log_error "Cannot enable enh. perm. text extr. in objectstore '${_OS_NAME}'"
    return 1
  fi
}


#-----------------------------------------------------------------
verifyTextExtractionNotAlreadyInserted() {
  _OS_NAME=$1
  _CLASS_NAME=$2

  _DATA='{  
    "query": "{
      admClassDefinition(repositoryIdentifier: \"'${_OS_NAME}'\", identifier: \"'${_CLASS_NAME}'\") {
        properties(includes: [\"TextIndexingPreprocessorDefinitions\"]) {
          ... on ObjectListProperty {
            objectListValue {
              properties(includes: [\"DisplayName\", \"TextIndexingPreprocessorAction\"]) {
                id
                ... on StringProperty {
                  stringValue
                }
                ... on ObjectProperty {
                  objectValue {
                    ... on IndependentObject {
                      objectReference {
                        identifier
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")

  _ERRORS=$(echo $RESPONSE | jq .errors)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then

    # TIPD Persistent Text Extract
    _TIPD=$(echo $RESPONSE | jq .data.admClassDefinition.properties[0].objectListValue[0].properties[0].stringValue | sed 's/null//g' 2>/dev/null)
    # TextIndexingPreprocessorAction
    _TIPA=$(echo $RESPONSE | jq .data.admClassDefinition.properties[0].objectListValue[0].properties[1].id | sed 's/null//g' 2>/dev/null)
    if [[ ! -z "${_TIPD}" && ! -z "{_TIPA}" ]]; then
      return 1
    fi
  else
    # echo $RESPONSE | jq .
    log_warning "Cannot verify TextIndexingPreprocessorDefinitions already installed, force new configuration" 
    return 0
  fi
  return 0
}

#-----------------------------------------------------------------
cacmsEnablePermanentTextExtraction() {
  _OS_ID=$1
  _OS_NAME=$2
  _CLASS_NAME=$3

  verifyTextExtractionNotAlreadyInserted "${_OS_NAME}" "${_CLASS_NAME}"
  if [[ $? -eq 1  ]]; then    
    log_warning "Permanent text extraction already enabled on '${_CLR_YELLOW}${_CLASS_NAME}${_CLR_GREEN}' in objectstore '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}'"
    return 0
  fi

  log_info "Enabling permanent text extraction on '${_CLR_YELLOW}${_CLASS_NAME}${_CLR_GREEN}' in objectstore '${_CLR_YELLOW}${_OS_NAME}${_CLR_GREEN}'"

  _DATA='{  
    "query": "mutation {
      admUpdateClassDefinition(
        repositoryIdentifier: \"'${_OS_ID}'\"
        identifier: \"Document\"
        classDefinitionProperties: {
          objectProperties: [
            {
              identifier: \"TextIndexingPreprocessorDefinitions\"
              dependentObjectListValue: {
                modify: [
                  {
                    insertAction: {}
                    properties:[
                      {DisplayName: \"TIPD Persistent Text Extract\"}
                    ]
                    objectProperties:[
                      {
                        identifier: \"TextIndexingPreprocessorAction\"
                        objectReferenceValue:{
                          identifier: \"{B83DD197-BC50-C401-87B5-8C63B9A00000}\"
                        }
                      }
                    ]
                  }
                ]
              }
            }
          ]
        }
      ){
        id
      }
    }"
  }'

  url="https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/content-services-graphql/graphql"
  RESPONSE=$(curl -sk -H "Authorization: Bearer ${ZEN_TK}" -H 'Accept: application/json' \
              -H 'Content-Type: application/json' -d "$_DATA" -X POST "${url}")

  _ERRORS=$(echo $RESPONSE | jq .errors)
  if [[ -z "${_ERRORS}" || "${_ERRORS}" = "null" ]]; then
    return 0
  else
    _ERR_MSG=$(echo $RESPONSE | jq .errors[0].extensions.serverErrorMessage 2>/dev/null | sed 's/"//g')
    log_error "Cannot enable text extraction on '${_CLASS_NAME}' in objectstore '${_OS_NAME}'"
    log_error "  ERROR: ${_ERR_MSG}"
    return 1
  fi
}

#-----------------------------------------------------------------
cacmsConfigureEnhPermTextExtraction() {
  local _ERR=0

  IFS=","
  _OBJECT_STORES=()
  read -a _OBJECT_STORES <<< "${CP4BA_INST_CCXAI_OBJECTSTORES}"
  unset IFS
  # loop for OS names
  for _OS_NAME in ${_OBJECT_STORES[@]}; 
  do 
    _OS_ID=$(graphQlGetObjectStoreIdByName "${_OS_NAME}")
    if [[ ! -z "${_OS_ID}" ]]; then

      cacmsEnablePermanentTextExtraction "${_OS_ID}" "${_OS_NAME}" "Document"

      cacmsEnableWatsonxExtractionAction "${_OS_ID}" "${_OS_NAME}"
      if [[ $? -eq 0 ]]; then

        _INDIP_OBJECTS=$(cacmsFindExistingEnhPermTextExtraction "${_OS_ID}")        
        if [[ ! -z "${_INDIP_OBJECTS}" ]]; then
          _LEN=$(echo "$_INDIP_OBJECTS" | jq '. | length')
          if [[ $_LEN -eq 0 ]]; then
            cacmsEnableEnhancedPermanentTextExtraction "${_OS_ID}" "${_OS_NAME}" "Document"
            if [[ $? -eq 1 ]]; then
              _ERR=1
            fi
          fi
        else
          log_error "Cannot get existing permanent text extraction items for objectstore '${_OS_NAME}'"
        fi
      else
        _ERR=1
      fi
    else
      log_error "Cannot obtain 'id', GenAI configuration not completed for objectstore '${_OS_NAME}'"
    fi
  done

  if [[ $_ERR -eq 1 ]]; then
    log_error "Enhanced permanent text extraction terminated with errors, check configuration and retry."    
  fi
  return $_ERR
}

#-----------------------------------------------------------------
# https://www.ibm.com/docs/en/cloud-paks/cp-biz-automation/26.0.0?topic=ccas-configuring-content-cortex-ai-services-support-external-mcp-clients
cacmsConfigureAIServicesSupportExtMCPClients() {
  log_info "Configure AI Services for MCP Clients"

  OAUTH_ADMIN_SECRET=$(oc get secret platform-oidc-credentials -n ${CP4BA_INST_NAMESPACE} -o jsonpath='{.data.OAUTH2_CLIENT_REGISTRATION_SECRET}' | base64 -d)  

  CLIENT_ID="mcp-server-$(openssl rand -hex 8)"
  CLIENT_SECRET="$(openssl rand -base64 32)"

#           "regexp:.*"
#         "allow_regexp_redirects": true,

#        \"http://localhost:8002/oauth/callback\",
#        \"http://localhost:8002/oauth/redirect\",
#        \"http://localhost:8002/auth/callback\",
#        \"http://127.0.0.1:8002/oauth/callback\",
#        \"$MCP_URL/oauth/callback\",
#        \"$MCP_URL/oauth/redirect\",
#        \"$MCP_URL/auth/callback\"

  MCP_URL="https://core-mcp-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}"

  RESPONSE=$(curl -sk -X POST -u "oauthadmin:$OAUTH_ADMIN_SECRET" \
    -H "Content-Type: application/json" \
    -d "{
      \"client_id\": \"$CLIENT_ID\",
      \"client_secret\": \"$CLIENT_SECRET\",
      \"client_name\": \"CCX Core MCP Server OAuth Client\",
      \"token_endpoint_auth_method\": \"client_secret_basic\",
      \"scope\": \"openid profile email\",
      \"grant_types\": [\"authorization_code\", \"refresh_token\"],
      \"response_types\": [\"code\", \"token\"],
      \"application_type\": \"web\",
      \"subject_type\": \"public\",
      \"redirect_uris\": [
        \"regexp:.*\"
      ],
      \"allow_regexp_redirects\": true,
      \"post_logout_redirect_uris\": [
        \"$MCP_URL/logout\"
      ],
      \"preauthorized_scope\": \"openid profile email\",
      \"introspect_tokens\": true
    }" \
    "https://cpd-${CP4BA_INST_NAMESPACE}.apps.${_CLUSTER_DOMAIN}/oidc/endpoint/OP/registration")

  if [[ ! -z "${RESPONSE}" ]]; then
    _REG_CLIENT_ID=$(echo "$RESPONSE" | jq .client_id | sed 's/"//g' | sed 's/null//g')
    _REG_CLIENT_SECRET=$(echo "$RESPONSE" | jq .client_secret | sed 's/"//g' | sed 's/null//g')
    _REG_CLIENT_NAME=$(echo "$RESPONSE" | jq .client_name | sed 's/"//g' | sed 's/null//g')
    log_info "  OIDC Endpoint name: ${_CLR_YELLOW}${_REG_CLIENT_NAME}${_CLR_GREEN}"
    log_info "  OIDC Endpoint id: ${_CLR_YELLOW}${_REG_CLIENT_ID}${_CLR_GREEN}"
    log_info "  OIDC Endpoint secret: ${_CLR_YELLOW}${_REG_CLIENT_SECRET}${_CLR_GREEN}"
  else
    log_error "Cannot register 'CCX Core MCP Server OAuth Client'"
  fi

  oc delete secret mcp-oauth-client-secret -n ${CP4BA_INST_NAMESPACE} 2>/dev/null 1>/dev/null
  
  oc create secret generic mcp-oauth-client-secret -n ${CP4BA_INST_NAMESPACE} \
    --from-literal=client_id="$CLIENT_ID" \
    --from-literal=client_secret="$CLIENT_SECRET" 2>/dev/null 1>/dev/null

  oc patch configmap ibm-ai-services-integration-config -n ${CP4BA_INST_NAMESPACE} --type=merge -p '{
    "data": {
      "oidc_client_secret": "mcp-oauth-client-secret"
    }
  }' 2>/dev/null 1>/dev/null

  cacmsCreateMcpConfigMap

  oc patch ccxaiservices ai-services -n ${CP4BA_INST_NAMESPACE} --type=merge -p '{
    "spec": {
      "core_mcp_server_configuration": {
        "custom_configmap": [
          {
            "name": "core-mcp-override-custom-configmap",
            "is_env": true
          }
        ]
      }
    }
  }' 2>/dev/null 1>/dev/null

  log_info "Restarting MCP Server Deploy"
  # Delete the pod (it will be recreated by the deployment)
  oc delete pod -n ${CP4BA_INST_NAMESPACE} -l app.kubernetes.io/name=ibm-core-mcp-server-deploy 2>/dev/null 1>/dev/null

  # Wait for new pod to be ready
  oc wait --for=condition=ready pod -n ${CP4BA_INST_NAMESPACE} -l app.kubernetes.io/name=ibm-core-mcp-server-deploy --timeout=300s 2>/dev/null 1>/dev/null

# Verify that all resources were created correctly:
# Secrets exist: mcp-oauth-client-secret and ibm-core-mcp-secret (Redis only)
# ConfigMaps exist: ibm-ai-services-integration-config and core-mcp-override-custom-configmap
# CCXAIServices custom resource ai-services is updated
# MCP server pod is running with correct environment variables (AUTH_MODE=dual and MCP_SERVER_BASE_URL set correctly)

}

#-----------------------------------------------------------------
cacmsRestartCmisGraphqlDeployments() {
  _waitDeploymentReady "${CP4BA_INST_CR_NAME}-cpe-deploy"
  log_info "Wait deployments CMIS/GRAPHQL restart..."
  sleep 15
  _restartAndWaitDeployment "${CP4BA_INST_CR_NAME}-cmis-deploy"
  sleep 30
  _restartAndWaitDeployment "${CP4BA_INST_CR_NAME}-graphql-deploy"
  sleep 60
  _waitDeploymentReady "${CP4BA_INST_CR_NAME}-navigator-deploy"
}

#-----------------------------------------------------------------
# https://www.ibm.com/docs/en/content-cortex/26.0.1?topic=services-downloading-extracting-content-cortex-ai-package
cacmsAIServiceSetup() {
  log_info "Configuring AI Services"
  
  cacmsCreateProvidersConfigSecrets

  cacmsDeployAIServices

  cacmsConfigureAIServicesSupportExtMCPClients

  cacmsAIServicesSetupMetadataPluginDesktops

  cacmsRestartCmisGraphqlDeployments

  cacmsActivateContentAssistantGenAI

  cacmsConfigureEnhPermTextExtraction

}

#-----------------------------------------------------------------
cacmsSetup() {
  createGlobalCACert
  createDefaultCACert
  installCACMSOperator
  createCACMSSecrets
  waitOpenSearchClusterReady
  sleep 5 # give security job time to complete
  createCACMSCluster
  waitCACMSClusterReady
}

#-----------------------------------------------------------------
downloadOrVerifyPackage() {
  if [[ ! -z "${CP4BA_INST_CACMS_PACKAGE_DYNAMIC_DOWNLOAD_VER}" ]]; then
    _OLOC=$(pwd)
    _TMP_PCKG_FOLDER="${_INST_TMP_FOLDER}/CACMS-$RANDOM"
    mkdir -p $_TMP_PCKG_FOLDER
    cd $_TMP_PCKG_FOLDER
    curl -sk -LO https://github.com/ibm-ecm/ibm-content-assistant-client-managed-software/archive/refs/heads/${CP4BA_INST_CACMS_PACKAGE_DYNAMIC_DOWNLOAD_VER}.zip 2>/dev/null 1>/dev/null 

    if [[ -f "./${CP4BA_INST_CACMS_PACKAGE_DYNAMIC_DOWNLOAD_VER}.zip" ]]; then
      unzip ./${CP4BA_INST_CACMS_PACKAGE_DYNAMIC_DOWNLOAD_VER}.zip 2>/dev/null 1>/dev/null 

      _IS_DYNAMIC_PACKAGE=1
      export CP4BA_INST_CACMS_PACKAGE_FOLDER="${_TMP_PCKG_FOLDER}/ibm-content-assistant-client-managed-software-${CP4BA_INST_CACMS_PACKAGE_DYNAMIC_DOWNLOAD_VER}"
      rm ./${CP4BA_INST_CACMS_PACKAGE_DYNAMIC_DOWNLOAD_VER}.zip 2>/dev/null 1>/dev/null 
    else
      log_error "Download failed for file ${CP4BA_INST_CACMS_PACKAGE_DYNAMIC_DOWNLOAD_VER}.zip"
    fi
    cd ${_OLOC}
  fi

  if [[ ! -d "${CP4BA_INST_CACMS_PACKAGE_FOLDER}" ]]; then
    log_error "CACMS package installation folder not found"
    log_warning "Update variable CP4BA_INST_CACMS_PACKAGE_FOLDER or CP4BA_INST_CACMS_PACKAGE_DYNAMIC_DOWNLOAD_VER and restart this tool."  
    exit 1
  fi

  log_info "Using CACMS package folder '${_CLR_YELLOW}${CP4BA_INST_CACMS_PACKAGE_FOLDER}${_CLR_GREEN}'"

}

#-----------------------------------------------------------------
removeDynamicPackage() {
  if [[ $_IS_DYNAMIC_PACKAGE -eq 1 ]]; then
    if [[ ! -z "${_TMP_PCKG_FOLDER}" && -d "${_TMP_PCKG_FOLDER}" ]]; then
      log_info "Removing CACMS dynamic package installation folder '${_CLR_YELLOW}${_TMP_PCKG_FOLDER}${_CLR_GREEN}'"
      rm -fr "${_TMP_PCKG_FOLDER}"
    fi
  fi
}

#-----------------------------------------------------------------
checkPrerequisites() {
  _ERROR=0
  _LOOP=0
  _LOOP_LIMIT=60

  if [[ -z "${CP4BA_INST_NAMESPACE}" ]]; then
    log_error "Namespace not defined in variable 'CP4BA_INST_NAMESPACE'"
    exit 1
  fi
  namespaceExist "${CP4BA_INST_NAMESPACE}"
  if [[ $? -eq 0 ]]; then
    log_error "Namespace '${CP4BA_INST_NAMESPACE}' doesn't exists."
    exit 1
  fi

  log_info "Wait CPE deployment"
  while true; 
  do
    resourceExist "${CP4BA_INST_NAMESPACE}" "deployment" "${CP4BA_INST_CR_NAME}-cpe-deploy"
    if [[ $? -eq 1 ]]; then
      return 0
    fi
    if [[ $_LOOP -eq $_LOOP_LIMIT ]]; then
      _ERROR=1
      break
    fi
    sleep 5
    _LOOP=$((_LOOP + 1))
  done

  if [[ $_ERROR -eq 1 ]]; then
    log_error "CPE deployment not found, cannot install CACMS without CPE."
    exit 1
  fi

}

log_msg "=============================================================="

if [[ "${_PREREQ_CHECK_ONLY}" = "true" ]]; then
  log_info "Content Assistant prerequisite check"

  # check package + fix
  cacmsCheckPackages

  log_info "Content Assistant prerequisite passed"
  exit 0
else
  log_info "Content Assistant installation and configuration in namespace '${_CLR_YELLOW}${CP4BA_INST_NAMESPACE}${_CLR_GREEN}'"
fi

setTemporaryFolder

checkPrerequisites

getClusterDomain

if [[ "${_CMD}" = "install" ]]; then
  if [[ "${CP4BA_INST_CACMS_INSTALL}" = "true" ]]; then

    getAdminZenToken

    #------------------------------------------------

    downloadOrVerifyPackage
    log_info "${_CLR_GREEN}Creating Content Assistant cluster in '${_CLR_YELLOW}${CP4BA_INST_NAMESPACE}${_CLR_GREEN}' namespace${_CLR_NC}"

    # wait any setup completion if part of a whole installation
    waitDeploymentsAndJobs

    cacmsSetup
    log_info "${_CLR_GREEN}Content Assistant cluster is ready.${_CLR_NC}"

    # wait any restarts
    sleep 30
    waitDeploymentsAndJobs

    cacmsAIServiceSetup
    log_info "${_CLR_GREEN}Content Assistant AI Service is ready.${_CLR_NC}"

    removeDynamicPackage

  else
    log_warning "Cannot install Content Assistant, variable CP4BA_INST_CACMS_INSTALL not defined or false."
  fi
else
  if [[ "${_CMD}" = "remove" ]]; then
    log_info "${_CLR_GREEN}Removing Content Assistant cluster from '${_CLR_YELLOW}${CP4BA_INST_NAMESPACE}${_CLR_GREEN}' namespace${_CLR_NC}"
    cacmsRemoveResources
    log_info "${_CLR_GREEN}Content Assistant cluster no longer exists.${_CLR_NC}"
  else
    log_error "Value for command -k not valid, use [install|remove]"
    usage
    exit 1
  fi
fi
exit 0
