# AWS & Kubernetes Security Best Practices

## Table of Contents
1. [IAM Security](#iam-security)
2. [Network Security](#network-security)
3. [Kubernetes Security](#kubernetes-security)
4. [Data Protection](#data-protection)
5. [Compliance & Audit](#compliance--audit)
6. [Incident Response](#incident-response)

---

## IAM Security

### 1. Principle of Least Privilege

**Policy Example: Application Service Role**

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ECRPushOnly",
      "Effect": "Allow",
      "Action": [
        "ecr:GetDownloadUrlForLayer",
        "ecr:BatchGetImage",
        "ecr:PutImage",
        "ecr:InitiateLayerUpload",
        "ecr:UploadLayerPart",
        "ecr:CompleteLayerUpload"
      ],
      "Resource": "arn:aws:ecr:us-east-1:123456789012:repository/transaction-service"
    },
    {
      "Sid": "SecretsManagerRead",
      "Effect": "Allow",
      "Action": [
        "secretsmanager:GetSecretValue"
      ],
      "Resource": "arn:aws:secretsmanager:us-east-1:123456789012:secret:banking-prod-*"
    },
    {
      "Sid": "S3LogsWrite",
      "Effect": "Allow",
      "Action": [
        "s3:PutObject",
        "s3:PutObjectAcl"
      ],
      "Resource": "arn:aws:s3:::banking-prod-logs-123456789012/*",
      "Condition": {
        "StringEquals": {
          "s3:x-amz-acl": ["private"]
        }
      }
    },
    {
      "Sid": "KMSDecrypt",
      "Effect": "Allow",
      "Action": [
        "kms:Decrypt",
        "kms:DescribeKey"
      ],
      "Resource": "arn:aws:kms:us-east-1:123456789012:key/*",
      "Condition": {
        "StringEquals": {
          "kms:ViaService": "s3.us-east-1.amazonaws.com"
        }
      }
    },
    {
      "Sid": "CloudWatchLogs",
      "Effect": "Allow",
      "Action": [
        "logs:CreateLogStream",
        "logs:PutLogEvents"
      ],
      "Resource": "arn:aws:logs:us-east-1:123456789012:log-group:/banking-prod/*"
    }
  ]
}
```

### 2. IAM Roles for Service Accounts (IRSA)

**Kubernetes Configuration:**

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: transaction-service
  namespace: banking-prod
  annotations:
    eks.amazonaws.com/role-arn: arn:aws:iam::123456789012:role/transaction-service-role

---
apiVersion: iam.aws/v1beta1
kind: IAMRole
metadata:
  name: transaction-service-role
spec:
  assumeRolePolicyDocument: |
    {
      "Version": "2012-10-17",
      "Statement": [
        {
          "Effect": "Allow",
          "Principal": {
            "Federated": "arn:aws:iam::123456789012:oidc-provider/oidc.eks.us-east-1.amazonaws.com/id/EXAMPLEID"
          },
          "Action": "sts:AssumeRoleWithWebIdentity",
          "Condition": {
            "StringEquals": {
              "oidc.eks.us-east-1.amazonaws.com/id/EXAMPLEID:sub": "system:serviceaccount:banking-prod:transaction-service"
            }
          }
        }
      ]
    }
  inlinePolicies:
    transaction-service-policy: $(ref secretmanager_policy.json)
```

### 3. Password Rotation Policy

```bash
# Rotate RDS master password
aws secretsmanager rotate-secret \
  --secret-id banking-prod-rds-password \
  --rotation-rules AutomaticallyAfterDays=30

# Setup rotation lambda
aws secretsmanager rotate-secret \
  --secret-id banking-prod-rds-password \
  --rotation-lambda-arn arn:aws:lambda:us-east-1:123456789012:function:rotate-rds-password \
  --rotation-rules AutomaticallyAfterDays=30,Duration=3h,ScheduleExpression='rate(30 days)'
```

---

## Network Security

### 1. VPC Isolation

```
┌─────────────────────────────────────────┐
│ VPC (10.0.0.0/16)                       │
├─────────────────────────────────────────┤
│ PUBLIC SUBNETS (10.0.1-3.0/24)          │
│ ├─ ALB                                  │
│ ├─ Bastion Hosts (if needed)            │
│ └─ NAT Gateways                         │
├─────────────────────────────────────────┤
│ PRIVATE SUBNETS (10.0.11-13.0/24)       │
│ ├─ EKS Worker Nodes                     │
│ └─ Pod Network (secondary CIDR)         │
├─────────────────────────────────────────┤
│ DB SUBNETS (10.0.21-23.0/24)           │
│ ├─ RDS PostgreSQL                       │
│ ├─ ElastiCache Redis                    │
│ └─ Secrets Manager Endpoints            │
└─────────────────────────────────────────┘
```

### 2. VPC Flow Logs

```bash
# Enable VPC Flow Logs to CloudWatch
aws ec2 create-flow-logs \
  --resource-type VPC \
  --resource-ids vpc-12345678 \
  --traffic-type ALL \
  --log-destination-type cloud-watch-logs \
  --log-group-name /aws/vpc/banking-prod \
  --deliver-logs-permission-role-arn arn:aws:iam::123456789012:role/vpc-flow-logs-role
```

### 3. Network ACLs Configuration

**Public Subnet NACL:**

| Rule | Protocol | Port | Source | Action |
|------|----------|------|--------|--------|
| 100 | TCP | 80 | 0.0.0.0/0 | ALLOW |
| 110 | TCP | 443 | 0.0.0.0/0 | ALLOW |
| 120 | TCP | 22 | 10.0.0.0/8 | ALLOW |
| 130 | TCP | 1024-65535 | 0.0.0.0/0 | ALLOW |
| 140 | TCP | 1024-65535 | 0.0.0.0/0 | ALLOW |

**Private Subnet NACL:**

| Rule | Protocol | Port | Source | Action |
|------|----------|------|--------|--------|
| 100 | TCP | 0-65535 | 10.0.0.0/16 | ALLOW |
| 110 | TCP | 1024-65535 | 0.0.0.0/0 | ALLOW |
| 120 | ALL | ALL | 127.0.0.1/32 | DENY |

---

## Kubernetes Security

### 1. Pod Security Standards (PSS)

```yaml
apiVersion: policy/v1beta1
kind: PodSecurityPolicy
metadata:
  name: restricted
spec:
  privileged: false
  allowPrivilegeEscalation: false
  requiredDropCapabilities:
    - ALL
  allowedCapabilities:
    - NET_BIND_SERVICE
  volumes:
    - 'configMap'
    - 'emptyDir'
    - 'projected'
    - 'secret'
    - 'downwardAPI'
    - 'persistentVolumeClaim'
  hostNetwork: false
  hostIPC: false
  hostPID: false
  runAsUser:
    rule: 'MustRunAsNonRoot'
  seLinux:
    rule: 'MustRunAs'
    seLinuxOptions:
      level: 's0:c123,c456'
  supplementalGroups:
    rule: 'RunAsAny'
  fsGroup:
    rule: 'MustRunAs'
  readOnlyRootFilesystem: true
```

### 2. RBAC Configuration

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: application-reader
  namespace: banking-prod
rules:
  - apiGroups: [""]
    resources: ["configmaps", "secrets"]
    verbs: ["get", "list"]
  - apiGroups: ["batch"]
    resources: ["jobs", "cronjobs"]
    verbs: ["get", "list"]

---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: application-reader-binding
  namespace: banking-prod
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: application-reader
subjects:
  - kind: ServiceAccount
    name: transaction-service
    namespace: banking-prod
```

### 3. Network Policies

```yaml
# Deny all by default
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: banking-prod
spec:
  podSelector: {}
  policyTypes:
    - Ingress
    - Egress

---
# Allow only specific traffic
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-transaction-service
  namespace: banking-prod
spec:
  podSelector:
    matchLabels:
      app: transaction-service
  policyTypes:
    - Ingress
    - Egress
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app: api-gateway
      ports:
        - protocol: TCP
          port: 3000
  egress:
    - to:
        - podSelector:
            matchLabels:
              app: auth-service
      ports:
        - protocol: TCP
          port: 3000
    - to:
        - namespaceSelector: {}
      ports:
        - protocol: TCP
          port: 53  # DNS
        - protocol: UDP
          port: 53
    - to:
        - podSelector: {}
      ports:
        - protocol: TCP
          port: 5432  # RDS
        - protocol: TCP
          port: 6379  # Redis
```

### 4. Secrets Management

```bash
# Create secret in AWS Secrets Manager
aws secretsmanager create-secret \
  --name banking-prod/db-password \
  --secret-string '{"username":"pgadmin","password":"SecurePassword123!"}'

# Mount in Kubernetes using External Secrets Operator
apiVersion: external-secrets.io/v1beta1
kind: SecretStore
metadata:
  name: aws-secrets
  namespace: banking-prod
spec:
  provider:
    aws:
      service: SecretsManager
      region: us-east-1
      auth:
        jwt:
          serviceAccountRef:
            name: transaction-service

---
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: db-credentials
  namespace: banking-prod
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: aws-secrets
    kind: SecretStore
  target:
    name: db-credentials
    creationPolicy: Owner
  data:
    - secretKey: password
      remoteRef:
        key: banking-prod/db-password
        property: password
```

---

## Data Protection

### 1. Encryption at Rest

```bash
# Enable EBS encryption by default
aws ec2 enable-ebs-encryption-by-default

# Enable S3 encryption
aws s3api put-bucket-encryption \
  --bucket banking-prod-logs-123456789012 \
  --server-side-encryption-configuration '{
    "Rules": [{
      "ApplyServerSideEncryptionByDefault": {
        "SSEAlgorithm": "aws:kms",
        "KMSMasterKeyID": "arn:aws:kms:us-east-1:123456789012:key/12345678"
      }
    }]
  }'

# Enable RDS encryption
aws rds create-db-instance \
  --storage-encrypted \
  --kms-key-id arn:aws:kms:us-east-1:123456789012:key/12345678
```

### 2. Encryption in Transit

```yaml
# TLS for Kubernetes API Server
apiVersion: v1
kind: Pod
metadata:
  name: secure-client
spec:
  containers:
    - name: client
      image: curlimages/curl
      command:
        - curl
        - --cacert /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
        - --header "Authorization: Bearer $(cat /var/run/secrets/kubernetes.io/serviceaccount/token)"
        - https://kubernetes.default.svc.cluster.local

---
# RDS SSL
DATABASE_URL: "postgresql://pgadmin:password@rds-endpoint:5432/bankingdb?sslmode=require"

---
# Redis TLS
REDIS_URL: "rediss://default:authtoken@redis-endpoint:6379"
```

### 3. Backup Encryption

```bash
# Create encrypted RDS snapshot
aws rds create-db-snapshot \
  --db-instance-identifier banking-prod-postgres \
  --db-snapshot-identifier banking-prod-postgres-$(date +%Y%m%d) \
  --kms-key-id arn:aws:kms:us-east-1:123456789012:key/12345678

# Copy snapshot to another region with encryption
aws rds copy-db-snapshot \
  --source-db-snapshot-identifier arn:aws:rds:us-east-1:123456789012:snapshot:banking-prod-postgres-20240510 \
  --target-db-snapshot-identifier banking-prod-postgres-backup-west \
  --kms-key-id arn:aws:kms:us-west-2:123456789012:key/87654321 \
  --region us-west-2
```

---

## Compliance & Audit

### 1. CloudTrail Logging

```bash
# Enable CloudTrail for all API calls
aws cloudtrail create-trail \
  --name banking-prod-trail \
  --s3-bucket-name banking-prod-cloudtrail-123456789012 \
  --is-multi-region-trail \
  --enable-log-file-validation

# Start logging
aws cloudtrail start-logging --trail-name banking-prod-trail
```

### 2. CloudWatch Audit

```bash
# Create custom metric filters for security events
aws logs put-metric-filter \
  --log-group-name /aws/eks/banking-prod \
  --filter-name UnauthorizedAPICallsMetricFilter \
  --filter-pattern '[time, request_id, event_name, result = "Unauthorized*", ...]' \
  --metric-transformations metricName=UnauthorizedAPICallsCount,metricValue=1
```

### 3. Compliance Scanning

```bash
# AWS Config compliance
aws configservice put-config-rule --config-rule file://encryption-enabled.json

# CIS Benchmark checks
sudo yum install awscli
aws accessanalyzer validate-policy --policy-document file://policy.json
```

---

## Incident Response

### 1. Security Incident Playbook

**Step 1: Detection**
- Monitor CloudWatch alarms
- Review CloudTrail logs
- Check SecurityHub findings
- Analyze VPC Flow Logs

**Step 2: Containment**
```bash
# Isolate affected instance
aws ec2 modify-instance-attribute \
  --instance-id i-1234567890abcdef0 \
  --groups sg-isolation

# Revoke IAM permissions
aws iam delete-access-key --user-name compromised-user --access-key-id AKIAIOSFODNN7EXAMPLE
```

**Step 3: Eradication**
- Rotate all affected credentials
- Update security groups
- Patch vulnerable systems
- Update WAF rules

**Step 4: Recovery**
- Restore from clean backups
- Verify system integrity
- Restore normal operations
- Update firewall rules

**Step 5: Lessons Learned**
- Document findings
- Update procedures
- Implement preventive measures
- Share knowledge internally

---

**Document Version**: 1.0
**Last Updated**: May 2026
**Status**: Production Ready
