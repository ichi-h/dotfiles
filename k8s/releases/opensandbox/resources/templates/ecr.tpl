apiVersion: v1
kind: Secret
metadata:
  name: ecr-reader-credentials
type: Opaque
data:
  AWS_ACCESS_KEY_ID: {{ required "Missing ECR access key ID" .Values.ecrReader.awsAccessKeyId | b64enc | quote }}
  AWS_SECRET_ACCESS_KEY: {{ required "Missing ECR secret access key" .Values.ecrReader.awsSecretAccessKey | b64enc | quote }}
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: ecr-refresh
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: ecr-refresh
  namespace: opensandbox
rules:
  # Server-side apply targets the named Secret even on first creation.
  - apiGroups: [""]
    resources: [secrets]
    resourceNames: [ecr-pull]
    verbs: [create, patch]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: ecr-refresh
  namespace: opensandbox
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: ecr-refresh
subjects:
  - kind: ServiceAccount
    name: ecr-refresh
    namespace: {{ .Release.Namespace }}
---
{{- define "opensandbox.ecrRefreshJob" }}
backoffLimit: 2
activeDeadlineSeconds: 180
template:
  spec:
    serviceAccountName: ecr-refresh
    restartPolicy: Never
    volumes:
      - name: config
        emptyDir:
          medium: Memory
    initContainers:
      - name: login
        image: public.ecr.aws/aws-cli/aws-cli:2.27.41
        envFrom:
          - secretRef:
              name: ecr-reader-credentials
        env:
          - name: AWS_REGION
            value: {{ .Values.ecrReader.region | quote }}
        command: ["/bin/bash", "-c"]
        args:
          - |
            set -euo pipefail
            credentials=$(aws ecr get-authorization-token --output text \
              --query 'authorizationData[0].[proxyEndpoint,authorizationToken]')
            read -r endpoint token <<< "$credentials"
            [[ "$endpoint" == https://* && -n "$token" && "$token" != None ]]
            config=$(printf '{"auths":{"%s":{"auth":"%s"}}}' "${endpoint#https://}" "$token" | base64 -w0)
            cat > /config/secret.yaml <<EOF
            apiVersion: v1
            kind: Secret
            metadata:
              name: ecr-pull
              namespace: opensandbox
            type: kubernetes.io/dockerconfigjson
            data:
              .dockerconfigjson: $config
            EOF
        volumeMounts:
          - name: config
            mountPath: /config
    containers:
      - name: apply
        image: registry.k8s.io/kubectl:v1.36.0
        args: [apply, --server-side, -f, /config/secret.yaml]
        volumeMounts:
          - name: config
            mountPath: /config
            readOnly: true
{{- end }}
apiVersion: batch/v1
kind: CronJob
metadata:
  name: ecr-refresh
spec:
  schedule: "0 */6 * * *"
  concurrencyPolicy: Forbid
  successfulJobsHistoryLimit: 1
  failedJobsHistoryLimit: 1
  jobTemplate:
    spec: {{ include "opensandbox.ecrRefreshJob" . | nindent 6 }}
---
apiVersion: batch/v1
kind: Job
metadata:
  name: ecr-bootstrap
  annotations:
    helm.sh/hook: post-install,post-upgrade
    helm.sh/hook-delete-policy: before-hook-creation,hook-succeeded
spec: {{ include "opensandbox.ecrRefreshJob" . | nindent 2 }}
