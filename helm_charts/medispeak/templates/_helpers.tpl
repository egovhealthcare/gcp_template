{{/*
Expand the name of the chart.
*/}}
{{- define "medispeak.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "medispeak.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "medispeak.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "medispeak.labels" -}}
helm.sh/chart: {{ include "medispeak.chart" . }}
{{ include "medispeak.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "medispeak.selectorLabels" -}}
app.kubernetes.io/name: {{ include "medispeak.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "medispeak.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "medispeak.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Container image for every medispeak workload, honouring an optional private registry
*/}}
{{- define "medispeak.image" -}}
{{- $imageTag := .Values.image.tag | default .Chart.AppVersion }}
{{- if .Values.registry.enabled }}
{{- if .Values.registry.port }}
{{- printf "%s:%v/%s:%s" .Values.registry.host .Values.registry.port .Values.image.repository $imageTag | quote }}
{{- else }}
{{- printf "%s/%s:%s" .Values.registry.host .Values.image.repository $imageTag | quote }}
{{- end }}
{{- else }}
{{- printf "%s:%s" .Values.image.repository $imageTag | quote }}
{{- end }}
{{- end }}

{{/*
env and envFrom blocks shared by every medispeak container
*/}}
{{- define "medispeak.envBlocks" -}}
{{- if or .Values.env .Values.envFromSecretKey }}
env:
  {{- range .Values.env }}
  - name: {{ .name }}
    {{- if .valueFrom }}
    valueFrom:
      {{- if .valueFrom.secretKeyRef }}
      secretKeyRef:
        name: {{ .valueFrom.secretKeyRef.name }}
        key: {{ .valueFrom.secretKeyRef.key }}
      {{- end }}
      {{- if .valueFrom.configMapKeyRef }}
      configMapKeyRef:
        name: {{ .valueFrom.configMapKeyRef.name }}
        key: {{ .valueFrom.configMapKeyRef.key }}
      {{- end }}
    {{- else }}
    value: {{ .value | quote }}
    {{- end }}
  {{- end }}
  {{- range .Values.envFromSecretKey }}
  - name: {{ .name }}
    valueFrom:
      secretKeyRef:
        name: {{ .secretName }}
        key: {{ .key }}
  {{- end }}
{{- end }}
{{- if or .Values.envFromConfigMap .Values.envFromSecret (and .Values.configMap.enabled .Values.configMap.data) (and .Values.secret.enabled .Values.secret.data) }}
envFrom:
  {{- range .Values.envFromConfigMap }}
  - configMapRef:
      name: {{ .name }}
      {{- if .prefix }}
      prefix: {{ .prefix }}
      {{- end }}
  {{- end }}
  {{- range .Values.envFromSecret }}
  - secretRef:
      name: {{ .name }}
      {{- if .prefix }}
      prefix: {{ .prefix }}
      {{- end }}
  {{- end }}
  {{- if and .Values.configMap.enabled .Values.configMap.data }}
  - configMapRef:
      name: {{ include "medispeak.fullname" . }}-config
  {{- end }}
  {{- if and .Values.secret.enabled .Values.secret.data }}
  - secretRef:
      name: {{ include "medispeak.fullname" . }}-secret
  {{- end }}
{{- end }}
{{- end }}
