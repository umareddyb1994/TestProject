# Step-by-Step Deployment Guide

## Complete Deployment Flow for Banking Platform

### Prerequisites Checklist

```
☐ AWS Account created
☐ AWS CLI v2 configured with credentials
☐ kubectl >= 1.24 installed
☐ Terraform >= 1.5 installed
☐ Docker installed (for building images)
☐ GitHub repository created
☐ Domain name registered and available
☐ Slack workspace configured (for notifications)
☐ PagerDuty account (optional, for alerts)
```

### AWS Account Setup

**Step 1: Create IAM User for Infrastructure Management**

```bash
# 1a: Create user
aws iam create-user --user-name terraform-admin

# 1b: Create access key
aws iam create-access-key --user-name terraform-admin

# 1c: Attach admin policy (for initial setup only)
aws iam attach-user-policy \
  --user-name terraform-admin \
  --policy-arn arn:aws:iam::aws:policy/AdministratorAccess

# 1d: Enable MFA
aws iam enable-mfa-device \
  --user-name terraform-admin \
  --serial-number arn:aws:iam::123456789012:mfa/terraform-admin \
  --authentication-code1 123456 \
  --authentication-code2 654321

# 1e: Configure AWS CLI
aws configure --profile terraform-admin
# Enter Access Key ID: [from step 1b]
# Enter Secret Access Key: [from step 1b]
# Default region: us-east-1
# Default output format: json
```

**Step 2: Create S3 Backend for Terraform State**

```bash
# Create S3 bucket
aws s3api create-bucket \
  --bucket terraform-state-banking-prod-123456789012 \
  --region us-east-1 \
  --profile terraform-admin

# Enable versioning
aws s3api put-bucket-versioning \
  --bucket terraform-state-banking-prod-123456789012 \
  --versioning-configuration Status=Enabled \
  --profile terraform-admin

# Enable encryption
aws s3api put-bucket-encryption \
  --bucket terraform-state-banking-prod-123456789012 \
  --server-side-encryption-configuration '{
    "Rules": [{
      "ApplyServerSideEncryptionByDefault": {
        "SSEAlgorithm": "AES256"
      }
    }]
  }' \
  --profile terraform-admin

# Block public access
aws s3api put-public-access-block \
  --bucket terraform-state-banking-prod-123456789012 \
  --public-access-block-configuration \
  "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true" \
  --profile terraform-admin

# Create DynamoDB table for state locking
aws dynamodb create-table \
  --table-name terraform-state-lock \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --provisioned-throughput ReadCapacityUnits=5,WriteCapacityUnits=5 \
  --region us-east-1 \
  --profile terraform-admin

# Enable encryption
aws dynamodb update-table \
  --table-name terraform-state-lock \
  --sse-specification Enabled=true,SSEType=KMS \
  --region us-east-1 \
  --profile terraform-admin
```

---

## Phase 1: Infrastructure Deployment (45-60 minutes)

### Step 1: Clone Repository

```bash
git clone https://github.com/your-org/banking-platform.git
cd banking-platform/02-terraform-iac/prod
```

### Step 2: Initialize Terraform

```bash
# Initialize Terraform (downloads providers)
terraform init

# Validate configuration
terraform validate

# Format check
terraform fmt -check -recursive

# Plan deployment
terraform plan -out=tfplan -var-file=terraform.tfvars

# Review plan output (should show 40-50 resources to create)
```

### Step 3: Deploy Infrastructure

```bash
# Apply Terraform configuration
terraform apply tfplan

# Wait for completion (45-60 minutes)
# Monitor progress in AWS Console

# Expected resources created:
# - VPC with subnets
# - EKS cluster (with control plane)
# - EC2 worker nodes
# - RDS database
# - ElastiCache cluster
# - ALB & Route53
# - KMS keys
# - Security groups

# Save outputs
terraform output > ../infrastructure-outputs.json
```

### Step 4: Verify Infrastructure

```bash
# Check EKS cluster status
aws eks describe-cluster \
  --name banking-platform-prod-eks \
  --region us-east-1

# Check RDS status
aws rds describe-db-instances \
  --db-instance-identifier banking-prod-postgres \
  --region us-east-1 | grep DBInstanceStatus

# Check ElastiCache status
aws elasticache describe-replication-groups \
  --replication-group-id banking-prod-redis \
  --region us-east-1 | grep Status

# Verify all resources healthy
aws resourcegroupstaggingapi get-resources \
  --tag-filters Key=Project,Values=banking-platform
```

---

## Phase 2: Kubernetes Configuration (20-30 minutes)

### Step 1: Configure kubectl

```bash
# Update kubeconfig
aws eks update-kubeconfig \
  --name banking-platform-prod-eks \
  --region us-east-1

# Verify access
kubectl cluster-info
kubectl get nodes
kubectl get svc -n kube-system
```

### Step 2: Create Namespaces

```bash
# Apply namespace configurations
kubectl apply -f ../../04-kubernetes-eks/namespaces/banking-prod-namespace.yaml

# Verify namespaces
kubectl get namespace
kubectl describe namespace banking-prod

# Check resource quotas
kubectl describe resourcequota -n banking-prod
```

### Step 3: Configure RBAC

```bash
# Create service accounts
kubectl apply -f ../../04-kubernetes-eks/deployments/transaction-service.yaml

# Verify service accounts
kubectl get serviceaccount -n banking-prod

# Check IRSA (IAM Roles for Service Accounts)
kubectl describe sa transaction-service -n banking-prod
```

### Step 4: Deploy Application

```bash
# Deploy transaction service
kubectl apply -f ../../04-kubernetes-eks/deployments/transaction-service.yaml

# Monitor deployment
kubectl rollout status deployment/transaction-service -n banking-prod --timeout=10m

# Check pod status
kubectl get pods -n banking-prod -w

# Verify pods are ready
kubectl get deployment -n banking-prod -o wide
```

### Step 5: Deploy Services & Ingress

```bash
# Deploy services
kubectl apply -f ../../04-kubernetes-eks/services/services.yaml

# Deploy ingress
kubectl apply -f ../../04-kubernetes-eks/ingress/ingress-alb.yaml

# Wait for ALB to be provisioned
kubectl get ingress -n banking-prod -w

# Get ALB DNS name
ALB_DNS=$(kubectl get ingress banking-ingress -n banking-prod \
  -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
echo "ALB DNS: $ALB_DNS"

# Verify services
kubectl get svc -n banking-prod
```

---

## Phase 3: Monitoring & Observability (15-20 minutes)

### Step 1: Create Monitoring Namespace

```bash
# Create namespace
kubectl create namespace monitoring

# Label namespace for Prometheus scraping
kubectl label namespace monitoring prometheus-scrape=enabled
```

### Step 2: Deploy Prometheus

```bash
# Apply Prometheus configuration
kubectl apply -f ../../06-monitoring-observability/prometheus/prometheus-config.yaml

# Wait for Prometheus pod to be ready
kubectl rollout status deployment/prometheus -n monitoring --timeout=5m

# Access Prometheus (port-forward for testing)
kubectl port-forward -n monitoring svc/prometheus 9090:9090 &
# Open: http://localhost:9090
```

### Step 3: Deploy AlertManager

```bash
# Create AlertManager config secret
kubectl create secret generic alertmanager-config \
  --from-file=../../06-monitoring-observability/prometheus/prometheus-config.yaml \
  -n monitoring

# Wait for AlertManager pod
kubectl rollout status deployment/alertmanager -n monitoring --timeout=5m

# Verify AlertManager (port-forward)
kubectl port-forward -n monitoring svc/alertmanager 9093:9093 &
# Open: http://localhost:9093
```

### Step 4: Deploy Grafana (Optional)

```bash
# Install Grafana via Helm (recommended)
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update

helm install grafana grafana/grafana \
  --namespace monitoring \
  --values ./grafana-values.yaml

# Get Grafana password
kubectl get secret grafana -n monitoring -o jsonpath="{.data.admin-password}" | base64 --decode

# Port-forward
kubectl port-forward -n monitoring svc/grafana 3000:80 &
# Open: http://localhost:3000 (username: admin)
```

---

## Phase 4: CI/CD Pipeline Setup (20-30 minutes)

### Step 1: Create ECR Repository

```bash
# Create ECR repository
aws ecr create-repository \
  --repository-name transaction-service \
  --encryption-configuration encryptionType=KMS \
  --region us-east-1

# Enable image scanning
aws ecr put-image-scanning-configuration \
  --repository-name transaction-service \
  --image-scanning-configuration scanOnPush=true \
  --region us-east-1

# Get repository URL
aws ecr describe-repositories \
  --repository-names transaction-service \
  --query 'repositories[0].repositoryUri' \
  --output text
```

### Step 2: Configure GitHub Actions Secrets

```bash
# Set GitHub secrets (in GitHub UI or via CLI)
gh secret set AWS_ACCOUNT_ID --body "123456789012"
gh secret set AWS_REGION --body "us-east-1"
gh secret set AWS_ROLE_ARN --body "arn:aws:iam::123456789012:role/github-actions-role"
gh secret set AWS_PROD_ROLE_ARN --body "arn:aws:iam::123456789012:role/github-actions-prod-role"
gh secret set SONAR_TOKEN --body "sonar-token-here"
gh secret set SLACK_WEBHOOK --body "https://hooks.slack.com/..."
```

### Step 3: Push CI/CD Workflow

```bash
# Copy workflow file
cp 05-cicd-pipeline/github-actions/main-workflow.yaml .github/workflows/main.yaml

# Commit and push
git add .github/workflows/main.yaml
git commit -m "Add CI/CD pipeline"
git push origin main

# Verify workflow in GitHub Actions
# Open: https://github.com/your-org/banking-platform/actions
```

---

## Phase 5: Security Configuration (20-25 minutes)

### Step 1: Enable CloudTrail

```bash
# Create S3 bucket for CloudTrail
aws s3api create-bucket \
  --bucket banking-prod-cloudtrail-123456789012 \
  --region us-east-1

# Enable CloudTrail
aws cloudtrail create-trail \
  --name banking-prod-trail \
  --s3-bucket-name banking-prod-cloudtrail-123456789012 \
  --is-multi-region-trail \
  --enable-log-file-validation \
  --region us-east-1

# Start logging
aws cloudtrail start-logging --trail-name banking-prod-trail
```

### Step 2: Configure VPC Flow Logs

```bash
# Enable VPC Flow Logs
aws ec2 create-flow-logs \
  --resource-type VPC \
  --resource-ids $(terraform output -json | jq -r '.vpc_id.value') \
  --traffic-type ALL \
  --log-destination-type cloud-watch-logs \
  --log-group-name /aws/vpc/banking-prod \
  --deliver-logs-permission-role-arn arn:aws:iam::123456789012:role/vpc-flow-logs-role
```

### Step 3: Enable AWS Config

```bash
# Create S3 bucket for Config
aws s3api create-bucket \
  --bucket banking-prod-config-123456789012 \
  --region us-east-1

# Setup AWS Config
aws configservice put-config-recorder \
  --config-recorder name=default,roleARN=arn:aws:iam::123456789012:role/aws-config-role

aws configservice start-config-recorder --config-recorder-names default
```

---

## Phase 6: Testing & Validation (30-40 minutes)

### Step 1: Health Check

```bash
# Check all pods are running
kubectl get pods -n banking-prod -o wide

# Check ingress
kubectl get ingress -n banking-prod

# Get application URL
APP_URL="https://banking.example.com"

# Test health endpoint
curl -I $APP_URL/health
# Should return 200 OK

# Load test (using wrk or ab)
wrk -t4 -c100 -d30s $APP_URL/api/transactions
```

### Step 2: Smoke Tests

```bash
# Run smoke tests
kubectl run smoke-tests \
  --image=banking-platform/smoke-tests:latest \
  --rm -it \
  -n banking-prod \
  -- npm run test:smoke

# Check logs
kubectl logs smoke-tests -n banking-prod

# Cleanup
kubectl delete pod smoke-tests -n banking-prod
```

### Step 3: Data Consistency Check

```bash
# Connect to database
PGPASSWORD=$DB_PASSWORD psql \
  -h $(terraform output -json | jq -r '.rds_address.value') \
  -U pgadmin \
  -d bankingdb \
  << EOF

-- Check tables
SELECT tablename FROM pg_tables WHERE schemaname='public';

-- Check row counts
SELECT tablename, n_live_tup as row_count 
FROM pg_stat_user_tables 
ORDER BY n_live_tup DESC;

-- Check replication status
SELECT slot_name, slot_type, active 
FROM pg_replication_slots;
EOF
```

### Step 4: Verify Monitoring

```bash
# Check Prometheus targets
curl -s http://localhost:9090/api/v1/targets | jq '.data.activeTargets | length'
# Should show 20+ targets

# Check AlertManager
curl -s http://localhost:9093/api/v1/alerts | jq '.data | length'
# Should show 0-5 alerts (no critical alerts)

# Test Slack notifications
# Trigger a test alert and verify Slack message
```

---

## Phase 7: Backup & DR Verification (30-45 minutes)

### Step 1: Test RDS Backup

```bash
# List backups
aws rds describe-db-snapshots \
  --db-instance-identifier banking-prod-postgres \
  --query 'DBSnapshots[0].[DBSnapshotIdentifier,SnapshotCreateTime,Status]'

# Test restore from backup (to new instance)
aws rds restore-db-instance-from-db-snapshot \
  --db-instance-identifier banking-prod-postgres-test-restore \
  --db-snapshot-identifier [snapshot-id-from-above] \
  --db-instance-class db.t3.medium

# Wait for restoration
aws rds wait db-instance-available \
  --db-instance-identifier banking-prod-postgres-test-restore

# Verify data
PGPASSWORD=$TEST_DB_PASSWORD psql \
  -h banking-prod-postgres-test-restore.c9akciq32.us-east-1.rds.amazonaws.com \
  -U pgadmin \
  -d bankingdb \
  -c "SELECT COUNT(*) FROM transactions;"

# Cleanup test instance
aws rds delete-db-instance \
  --db-instance-identifier banking-prod-postgres-test-restore \
  --skip-final-snapshot
```

### Step 2: Test Kubernetes Backup

```bash
# Export all resources
kubectl get all -n banking-prod -o yaml > kubernetes-backup.yaml

# Verify backup file
grep -c "kind:" kubernetes-backup.yaml  # Should show multiple resources

# Archive to S3
aws s3 cp kubernetes-backup.yaml \
  s3://banking-prod-backups-123456789012/k8s-backups/$(date +%Y%m%d)/
```

### Step 3: DR Drill Simulation

```bash
# Simulate single pod failure
kubectl delete pod $(kubectl get pod -n banking-prod \
  -l app=transaction-service -o jsonpath='{.items[0].metadata.name}') \
  -n banking-prod

# Verify pod restarts
kubectl get pods -n banking-prod -w

# Verify application still responsive
curl -I https://banking.example.com/health
```

---

## Phase 8: Go-Live Checklist (Final 24 hours)

```
Infrastructure
☐ All 3 AZs have nodes
☐ RDS Multi-AZ active
☐ ElastiCache multi-node
☐ ALB in multiple AZs
☐ DNS propagated globally

Applications
☐ All pods running (3+ replicas)
☐ HPA configured and tested
☐ Rolling update tested
☐ Graceful shutdown working

Monitoring
☐ Prometheus scraping targets
☐ Grafana dashboards created
☐ AlertManager rules active
☐ Slack notifications working

Security
☐ IAM roles attached
☐ Secrets configured
☐ Network policies applied
☐ CloudTrail logging

Backups & DR
☐ RDS automated backups
☐ Kubernetes state backed up
☐ Cross-region replica ready
☐ DR drill passed

Documentation
☐ Runbooks written
☐ Contact list updated
☐ Architecture docs complete
☐ Troubleshooting guide ready

Team Readiness
☐ All staff trained
☐ On-call rotation established
☐ Escalation procedures documented
☐ War room setup tested
```

---

## Production Support

### Daily Tasks

```bash
# Morning checklist
kubectl get nodes -o wide
kubectl get pods -n banking-prod
kubectl top nodes
kubectl top pods -n banking-prod
aws rds describe-db-instances --query 'DBInstances[0].[DBInstanceIdentifier,DBInstanceStatus]'

# Monitor key metrics
curl -s http://prometheus:9090/api/v1/query?query=up | jq '.data.result | length'

# Check logs for errors
kubectl logs -n banking-prod -l app=transaction-service --tail=100 | grep ERROR

# Verify backups
aws rds describe-db-snapshots --query 'DBSnapshots[0].SnapshotCreateTime'
```

### Weekly Tasks

```bash
# Backup verification
bash 08-disaster-recovery/backup-verification.sh

# Performance analysis
terraform output > weekly-baseline.json

# Security scanning
trivy image 123456789012.dkr.ecr.us-east-1.amazonaws.com/transaction-service:latest

# Cost optimization
aws ce get-cost-and-usage --time-period Start=2024-05-01,End=2024-05-31
```

### Monthly Tasks

```bash
# DR drill
bash 08-disaster-recovery/dr-drill.sh

# Database maintenance
# - Vacuum analyze
# - Index maintenance
# - Query optimization

# Security audit
aws iam get-account-authorization-details

# Capacity planning
# - Review growth trends
# - Forecast resources
# - Update scaling policies
```

---

**Document Version**: 1.0
**Last Updated**: May 2026
**Status**: Production Ready
**Estimated Duration**: 3-4 hours for complete deployment
