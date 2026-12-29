# cp4ba-content-assistant

Last update 2026-12-29

## Install examples

### [Option 1] Install new environment with content assistant
```bash

export CP4BA_INST_GENAI_ENABLED="true"
export CP4BA_INST_GENAI_WX_APIKEY="..."
export CP4BA_INST_GENAI_WX_PRJ_ID="..."
export CP4BA_INST_CACMS_AIPROVIDER_API_KEY="${CP4BA_INST_GENAI_WX_APIKEY}"
export CP4BA_INST_CACMS_AIPROVIDER_SPACE_ID="..."
export CP4BA_INST_CACMS_AIPROVIDER_COS_CONN_ID="..."

_VV=26.0.5
_KK=26.0.0-IF005
_PTC=/home/$USER/cp4ba-projects/cp4ba-installations/configs26
CONFIG_FILE=${_PTC}/env1-authoring-baw-cacms.properties
./cp4ba-one-shot-installation.sh -c ${CONFIG_FILE} -m -v ${_VV} -k ${_KK}
```

### [Option 2] Install content assistant cluster on already deployed environment with CCx
```bash

export CP4BA_INST_GENAI_ENABLED="true"
export CP4BA_INST_GENAI_WX_APIKEY="..."
export CP4BA_INST_GENAI_WX_PRJ_ID="..."
export CP4BA_INST_CACMS_AIPROVIDER_API_KEY="${CP4BA_INST_GENAI_WX_APIKEY}"
export CP4BA_INST_CACMS_AIPROVIDER_SPACE_ID="..."
export CP4BA_INST_CACMS_AIPROVIDER_COS_CONN_ID="..."

_PTC=/home/$USER/cp4ba-projects/cp4ba-installations/configs26
CONFIG_FILE=${_PTC}/env1-authoring-(--select-your-env--).properties
./cp4ba-content-assistant.sh -c ${CONFIG_FILE} -k install
```


