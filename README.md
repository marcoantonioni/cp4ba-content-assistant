# cp4ba-content-assistant

2026-12-12 Work in progress ...

## Install examples

Install content assistant cluster on custom opensearch cluster
```bash

export CP4BA_INST_GENAI_ENABLED="true"
export CP4BA_INST_GENAI_WX_APIKEY="..."
export CP4BA_INST_GENAI_WX_PRJ_ID="..."
export CP4BA_INST_CACMS_AIPROVIDER_API_KEY="${CP4BA_INST_GENAI_WX_APIKEY}"
export CP4BA_INST_CACMS_AIPROVIDER_SPACE_ID="..."
export CP4BA_INST_CACMS_AIPROVIDER_COS_CONN_ID="..."

_PTC=/home/$USER/cp4ba-projects/cp4ba-installations/configs26
CONFIG_FILE=${_PTC}/env1-runtime-opensearch-foundation.properties
./cp4ba-content-assistant.sh -c ${CONFIG_FILE} -k install
```


