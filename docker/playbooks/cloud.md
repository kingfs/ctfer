# Cloud / containers

1. Identify the platform: Kubernetes API, container runtime, S3/MinIO, cloud
   metadata endpoint, or a mounted service-account token.
2. Check the token/credential scope before escalating:
   `kubectl auth can-i --list`, `aws sts get-caller-identity`, `mc alias list`.
3. Kubernetes: namespaces, secrets, service accounts, RBAC, pod exec.
4. Object storage: list buckets, ACLs, versioning, presigned URLs.
5. Metadata: `169.254.169.254` (IMDSv1/v2) only from the target, and only when
   the challenge scope allows it.

## Rules

- Do not attack the platform control plane; stay inside the challenge account.
- Record the exact credential and its scope; do not paste tokens into notes.
