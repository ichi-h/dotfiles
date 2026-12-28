# The CA is mounted at runtime when the GitHub gateway is enabled.
if [ -r /etc/github-gateway/ca.crt ] && [ -s /etc/github-gateway/ca.crt ]; then
    export HTTPS_PROXY=http://github-gateway.github-gateway.svc:8080
    export https_proxy="$HTTPS_PROXY"
    export GIT_SSL_CAINFO=/etc/github-gateway/ca.crt GIT_TERMINAL_PROMPT=0
    export SSL_CERT_FILE=/etc/github-gateway/ca.crt
    export NIX_SSL_CERT_FILE="$SSL_CERT_FILE"
    export NODE_EXTRA_CA_CERTS="$SSL_CERT_FILE" PIP_CERT="$SSL_CERT_FILE"
    export REQUESTS_CA_BUNDLE="$SSL_CERT_FILE" CURL_CA_BUNDLE="$SSL_CERT_FILE"
    export NPM_CONFIG_AUDIT=false NPM_CONFIG_FUND=false PIP_DISABLE_PIP_VERSION_CHECK=1
    export GOPROXY=https://proxy.golang.org GOSUMDB=sum.golang.org
    export GH_TOKEN=placeholder GH_PROMPT_DISABLED=1
fi
