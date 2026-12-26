{{- define "new-api.console" -}}
# Browsers may reuse the setup credentials on other requests to this host.
map $http_authorization $console_auth {
    ~*^Basic\s+ "";
    default $http_authorization;
}
map $request_method $setup_realm {
    default "New API setup";
    GET off;
    HEAD off;
}
map "$request_method:$http_origin" $setup_allowed {
    default 0;
    ~^(GET|HEAD): 1;
    "POST:https://{{ .Values.host }}" 1;
}
server {
    listen 8080 default_server;
    server_name {{ .Values.host }};
    if ($host != {{ .Values.host }}) { return 404; }
    access_log off;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Proto https;
    # Use only the socket peer for IP quotas, even on the private network.
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header Forwarded "";
    proxy_set_header Authorization $console_auth;
    auth_basic_user_file /etc/new-api-auth/users;
    add_header X-Frame-Options DENY always;

    location ~ ^/setup/?$ {
        auth_basic "New API setup";
        limit_except GET { deny all; }
        proxy_pass http://127.0.0.1:3000;
    }
    # GET is used on every page load. The write creates the first root user.
    location = /api/setup {
        if ($setup_allowed = 0) { return 403; }
        auth_basic $setup_realm;
        proxy_pass http://127.0.0.1:3000/api/setup;
    }
    location = /api/user/register { return 403; }
    # New API also accepts /:mode/mj/... as a relay route.
    location ~ ^/[^/]+/mj/(image|submit|task|insight-face)(/|$) { return 404; }
    location /api/ {
        proxy_pass http://127.0.0.1:3000/api/;
    }
    # Rsbuild emits bundles and lazy-loaded chunks under /static/.
    location /static/ {
        limit_except GET { deny all; }
        proxy_pass http://127.0.0.1:3000/static/;
    }
    location /assets/ {
        limit_except GET { deny all; }
        proxy_pass http://127.0.0.1:3000/assets/;
    }
    location ~ ^/(favicon\.ico|logo\.png|pay-(apple|card|google)\.png|waffo-logo-(dark|light)\.svg)$ {
        limit_except GET { deny all; }
        proxy_pass http://127.0.0.1:3000;
    }
    # Serve the SPA shell for dashboard deep links, never relay their paths.
    location ~ ^/((401|403|404|500|503|about|channels|chat|chat2link|console|dashboard|errors|forgot-password|keys|login|models|oauth|otp|playground|pricing|privacy-policy|profile|rankings|redemption-codes|request-processing|reset|security|sign-in|subscriptions|system-info|system-settings|task-plugins|usage-logs|user|user-agreement|users|wallet)(/.*)?)?$ {
        limit_except GET { deny all; }
        rewrite ^ / break;
        proxy_pass http://127.0.0.1:3000;
    }
    location / { return 404; }
}
{{- end -}}
