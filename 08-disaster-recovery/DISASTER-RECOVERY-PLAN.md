# Disaster Recovery Plan & High Availability

## Executive Summary

This document outlines the comprehensive Disaster Recovery (DR) strategy for the banking platform, targeting:
- **RTO (Recovery Time Objective)**: 1 hour
- **RPO (Recovery Point Objective)**: 15 minutes
- **Service Level Agreement (SLA)**: 99.99% uptime

---

## Table of Contents
1. [Infrastructure Redundancy](#infrastructure-redundancy)
2. [Backup Strategy](#backup-strategy)
3. [Failover Procedures](#failover-procedures)
4. [DR Testing](#dr-testing)
5. [Monitoring & Alerting](#monitoring--alerting)
6. [Recovery Procedures](#recovery-procedures)

---

## Infrastructure Redundancy

### Multi-AZ Architecture

```
PRODUCTION ENVIRONMENT (US-EAST-1)
├─ Availability Zone A (us-east-1a)
│  ├─ Public Subnet: 10.0.1.0/24
│  │  └─ ALB Instance
│  ├─ Private Subnet: 10.0.11.0/24
│  │  └─ EKS Nodes (2+)
│  └─ DB Subnet: 10.0.21.0/24
│     ├─ RDS Primary (when in AZ-A)
│     └─ ElastiCache Primary
│
├─ Availability Zone B (us-east-1b)
│  ├─ Public Subnet: 10.0.2.0/24
│  │  └─ ALB Instance
│  ├─ Private Subnet: 10.0.12.0/24
│  │  └─ EKS Nodes (2+)
│  └─ DB Subnet: 10.0.22.0/24
│     ├─ RDS Standby (automatic failover)
│     └─ ElastiCache Replica
│
└─ Availability Zone C (us-east-1c)
   ├─ Public Subnet: 10.0.3.0/24
   │  └─ ALB Instance
   ├─ Private Subnet: 10.0.13.0/24
   │  └─ EKS Nodes (2+)
   └─ DB Subnet: 10.0.23.0/24
      └─ RDS Read Replica / ElastiCache Replica

DISASTER RECOVERY SITE (US-WEST-2) - COLD STANDBY
├─ Read Replica RDS Database
├─ Cross-region replication
├─ Backup storage
└─ Runbook documentation
```

### Auto Scaling Configuration

```yaml
# Cluster Autoscaler Settings
Min Nodes: 3
Max Nodes: 20
Scale-up Threshold: Pod pending > 10 seconds
Scale-down Threshold: Utilization < 50% for 10 minutes

# Node Group Distribution
Primary Group (On-Demand):
  - Instance Types: m5.2xlarge, m5.4xlarge
  - Desired: 5 nodes
  - Min: 3, Max: 15

Spot Group:
  - Instance Types: m5.2xlarge, m5.4xlarge, m6.2xlarge
  - Desired: 2 nodes
  - Min: 1, Max: 5

# HPA Settings per Service
Transaction Service:
  Min Replicas: 3
  Max Replicas: 10
  Target CPU: 70%
  Target Memory: 80%

Payment Service:
  Min Replicas: 5
  Max Replicas: 15
  Target CPU: 70%
  Target Memory: 80%

Auth Service:
  Min Replicas: 3
  Max Replicas: 10
  Target CPU: 70%
  Target Memory: 80%
```

---

## Backup Strategy

### RDS Backup Configuration

**Automated Backups:**
```
Backup Frequency: Daily
Backup Window: 02:00-03:00 UTC (low traffic)
Retention Period: 35 days
Storage Type: Automated backup storage
Cross-Region Replication: Enabled (us-west-2)
Point-in-Time Recovery: 35 days back
```

**Recovery Scenario:**
```
Backup Size: 500GB
Full Restore Time: 10-15 minutes
PITR Restore Time: 15-20 minutes
RPO: 0 minutes (synchronous replication)
```

**Backup Script:**
```bash
#!/bin/bash
# Create manual snapshot for critical backups

DATE=$(date +%Y%m%d_%H%M%S)
SNAPSHOT_ID="banking-prod-postgres-${DATE}"

# Create snapshot
aws rds create-db-snapshot \
  --db-instance-identifier banking-prod-postgres \
  --db-snapshot-identifier ${SNAPSHOT_ID} \
  --tags Key=Type,Value=Manual Key=Retention,Value=365days

# Wait for snapshot to complete
aws rds wait db-snapshot-available \
  --db-snapshot-identifier ${SNAPSHOT_ID}

# Copy to another region
aws rds copy-db-snapshot \
  --source-db-snapshot-identifier arn:aws:rds:us-east-1:123456789012:snapshot:${SNAPSHOT_ID} \
  --target-db-snapshot-identifier ${SNAPSHOT_ID}-west \
  --kms-key-id arn:aws:kms:us-west-2:123456789012:key/87654321 \
  --region us-west-2

# Encrypt snapshot
aws rds modify-db-snapshot-attribute \
  --db-snapshot-identifier ${SNAPSHOT_ID} \
  --attribute-name restore \
  --values-to-add arn:aws:iam::123456789012:root
```

### Application Data Backup

**S3 Backup Strategy:**

```
Bucket: banking-prod-backups-123456789012
├─ Application logs
│  ├─ Retention: 90 days
│  └─ Transition to Glacier: Day 30
├─ Database exports
│  ├─ Frequency: Daily at 03:00 UTC
│  ├─ Format: PostgreSQL dump (logical backup)
│  └─ Retention: 1 year
├─ Configuration backups
│  ├─ Frequency: Weekly
│  ├─ Contents: K8s manifests, Terraform state
│  └─ Retention: 3 years
└─ Disaster recovery documentation
   ├─ Runbooks
   ├─ Contact lists
   └─ Recovery procedures
```

**Backup Lifecycle Policy:**
```json
{
  "Rules": [
    {
      "Id": "LogsArchive",
      "Filter": {"Prefix": "logs/"},
      "Status": "Enabled",
      "Transitions": [
        {
          "Days": 30,
          "StorageClass": "GLACIER"
        },
        {
          "Days": 365,
          "StorageClass": "DEEP_ARCHIVE"
        }
      ],
      "Expiration": {
        "Days": 2555
      }
    }
  ]
}
```

### Kubernetes State Backup

```bash
#!/bin/bash
# Backup Kubernetes manifests and configurations

BACKUP_DATE=$(date +%Y%m%d_%H%M%S)
BACKUP_DIR="k8s-backup-${BACKUP_DATE}"

mkdir -p $BACKUP_DIR

# Export all resources by namespace
kubectl get all -n banking-prod -o yaml > $BACKUP_DIR/all-resources.yaml

# Export ConfigMaps and Secrets
kubectl get configmaps -n banking-prod -o yaml > $BACKUP_DIR/configmaps.yaml
kubectl get secrets -n banking-prod -o yaml > $BACKUP_DIR/secrets.yaml

# Export RBAC policies
kubectl get roles,rolebindings -n banking-prod -o yaml > $BACKUP_DIR/rbac.yaml

# Export ingress and services
kubectl get ingress,services -n banking-prod -o yaml > $BACKUP_DIR/network.yaml

# Upload to S3
aws s3 cp $BACKUP_DIR s3://banking-prod-backups-123456789012/k8s-backups/$BACKUP_DATE/ --recursive

# Cleanup local backup
rm -rf $BACKUP_DIR
```

### Backup Verification Schedule

```
Weekly (Every Sunday at 08:00 UTC):
├─ Test RDS restore from automated backup
├─ Verify S3 backup integrity
└─ Check ElastiCache snapshots

Monthly (1st of month at 08:00 UTC):
├─ Full restore test in non-production
├─ Validate data consistency
├─ Document any issues
└─ Update recovery procedures

Quarterly (Jan 1, Apr 1, Jul 1, Oct 1):
├─ Full DR drill
├─ Cross-region failover test
├─ Validate communication channels
└─ Update contact list
```

---

## Failover Procedures

### Scenario 1: Pod Failure (RTO: 30 seconds)

**Detection:**
```
Condition: Pod crashes or becomes unresponsive
Signal: Liveness probe fails 3 times (30 seconds)
Alert: Immediate PagerDuty alert
```

**Automatic Recovery:**
```
Timeline:
  0s    - Pod crash detected
  10s   - Pod marked for termination
  20s   - New pod scheduled on healthy node
  30s   - New pod becomes ready
  45s   - Traffic restored

Verification:
  - kubectl describe pod <pod-name>
  - Check application logs
  - Verify metrics in Prometheus
```

### Scenario 2: Node Failure (RTO: 2-5 minutes)

**Detection:**
```
Condition: Node unavailable
Signal: Node not responding to kubelet checks
Alert: Slack notification in #alerts
```

**Automatic Recovery:**
```
Timeline:
  0s      - Node failure detected
  30s     - Pods marked for eviction
  60s     - Pods rescheduled to healthy nodes
  2m      - Cluster Autoscaler detects load increase
  3m      - New nodes launching
  5m      - New nodes ready, pods scheduled
  7m      - Full capacity restored

Commands:
  kubectl drain <node-name> --ignore-daemonsets
  kubectl delete node <node-name>
  aws ec2 terminate-instances --instance-ids i-1234567890abcdef0
```

### Scenario 3: AZ Failure (RTO: 5-15 minutes)

**Detection:**
```
Condition: Entire AZ unavailable
Signal: Multiple node failures in same AZ
Alert: PagerDuty Critical + Slack @channel
```

**Automatic Recovery:**
```
Timeline:
  0m    - AZ failure detected
  1m    - Pods rescheduled to other AZs
  2m    - HPA scales up due to increased load
  3m    - Cluster Autoscaler launches nodes
  5m    - Database RDS failover (1-2 min)
  7m    - ElastiCache failover (30-60 sec)
  10m   - All services operational
  15m   - Full capacity restored

Database Failover:
  - RDS Multi-AZ automatic failover: 1-2 minutes
  - DNS updated: ~30 seconds
  - Application reconnects: ~1 minute

ElastiCache Failover:
  - Automatic failover enabled: 30-60 seconds
  - No data loss (synchronous replication)
  - Applications reconnect automatically
```

### Scenario 4: Regional Disaster (RTO: 1 hour)

**Detection:**
```
Condition: Entire region unavailable
Signal: All connectivity lost to region
Alert: Executive escalation + war room activation
```

**Manual Recovery:**
```
Phase 1: Assessment (10-15 minutes)
  ├─ Confirm region failure
  ├─ Activate disaster recovery team
  ├─ Open war room (Slack + Conference bridge)
  └─ Notify stakeholders

Phase 2: Activate Standby (20-30 minutes)
  ├─ Promote RDS read replica (us-west-2)
  ├─ Update Route53 (DNS cutover: 5 min)
  ├─ Scale EKS cluster in us-west-2
  └─ Deploy applications

Phase 3: Validation (10-15 minutes)
  ├─ Run smoke tests
  ├─ Verify data consistency
  ├─ Check all services operational
  └─ Monitor error rates

Phase 4: Communication (Ongoing)
  ├─ Update customer status page
  ├─ Send notifications
  ├─ Hourly updates to stakeholders
  └─ Post-mortem documentation

Total RTO: 1 hour (from detection to full recovery)
```

**Detailed Commands:**

```bash
#!/bin/bash
# Regional failover playbook

TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_FILE="failover-${TIMESTAMP}.log"

# Step 1: Promote RDS read replica
echo "[$(date)] Promoting RDS read replica..." | tee -a $LOG_FILE

aws rds promote-read-replica \
  --db-instance-identifier banking-prod-postgres-west-replica \
  --region us-west-2 | tee -a $LOG_FILE

# Wait for promotion
aws rds wait db-instance-available \
  --db-instance-identifier banking-prod-postgres-west-replica \
  --region us-west-2

# Step 2: Update Route53 for DNS failover
echo "[$(date)] Updating Route53 DNS..." | tee -a $LOG_FILE

aws route53 change-resource-record-sets \
  --hosted-zone-id Z12345EXAMPLE \
  --change-batch file://failover-dns-changes.json \
  --region us-east-1 | tee -a $LOG_FILE

# Step 3: Scale EKS cluster in us-west-2
echo "[$(date)] Scaling EKS cluster..." | tee -a $LOG_FILE

aws eks update-nodegroup-config \
  --cluster-name banking-platform-prod-eks \
  --nodegroup-name primary \
  --scaling-config minSize=5,maxSize=20,desiredSize=10 \
  --region us-west-2 | tee -a $LOG_FILE

# Step 4: Deploy applications
echo "[$(date)] Deploying applications..." | tee -a $LOG_FILE

aws eks update-kubeconfig \
  --name banking-platform-prod-eks \
  --region us-west-2

kubectl apply -f 04-kubernetes-eks/namespaces/
kubectl apply -f 04-kubernetes-eks/deployments/
kubectl apply -f 04-kubernetes-eks/services/
kubectl apply -f 04-kubernetes-eks/ingress/

# Step 5: Verify deployment
echo "[$(date)] Verifying deployment..." | tee -a $LOG_FILE

kubectl wait --for=condition=ready pod \
  -l app=transaction-service \
  -n banking-prod \
  --timeout=600s

# Step 6: Run smoke tests
echo "[$(date)] Running smoke tests..." | tee -a $LOG_FILE

kubectl run smoke-tests \
  --image=banking-platform/smoke-tests:latest \
  --restart=Never \
  -n banking-prod \
  -- npm run test:smoke:prod

echo "[$(date)] Failover complete!" | tee -a $LOG_FILE
```

---

## DR Testing

### Quarterly DR Drill Checklist

**Pre-Test (1 week before)**
- [ ] Notify all stakeholders
- [ ] Prepare test environment
- [ ] Document baseline metrics
- [ ] Backup production data
- [ ] Test backup restoration

**Test Day (4 hours)**

**Hour 1: Preparation**
- [ ] Activate war room
- [ ] Start recording communication
- [ ] Document start time
- [ ] Deploy test environment

**Hour 2-3: Failover**
- [ ] Simulate primary region failure
- [ ] Execute failover procedures
- [ ] Update DNS records
- [ ] Monitor metrics

**Hour 4: Validation**
- [ ] Run all smoke tests
- [ ] Verify data consistency
- [ ] Check service functionality
- [ ] Document issues
- [ ] Restore production

**Post-Test (1 day after)**
- [ ] Collect all logs and metrics
- [ ] Document lessons learned
- [ ] Update procedures
- [ ] Share findings with team
- [ ] Close action items

### Testing Matrix

```
Test Type        | Frequency | Duration | Environment | Scope
-----------------|-----------|----------|-------------|--------
Backup Test      | Weekly    | 30 min   | Dev         | Single DB
RDS Failover     | Monthly   | 60 min   | Staging     | Multi-AZ
EKS Failover     | Monthly   | 90 min   | Staging     | Full cluster
Regional DR      | Quarterly | 240 min  | Prod (read) | Full stack
Data Consistency | Monthly   | 120 min  | Dev         | All data
```

---

## Monitoring & Alerting

### Key Metrics to Monitor

**Database Metrics:**
```
- RDS CPU: Alert if > 80% for 5 minutes
- RDS Connections: Alert if > 400/500
- RDS Replication Lag: Alert if > 10 seconds
- RDS Storage: Alert if > 85% utilized
- RDS Read Latency: Alert if > 100ms
- RDS Write Latency: Alert if > 100ms
```

**EKS Cluster Metrics:**
```
- Node Count: Alert if < minimum
- Pod Pending: Alert if > 5 pods for 10 minutes
- Pod Evictions: Alert if > 10 in 1 hour
- Node Pressure: Alert immediately
- API Server Latency: Alert if > 200ms
```

**Application Metrics:**
```
- Request Latency (p99): Alert if > 500ms
- Error Rate: Alert if > 1%
- Pod CPU: Alert if > 80% sustained
- Pod Memory: Alert if > 90%
- Disk Usage: Alert if > 85%
```

**Infrastructure Metrics:**
```
- VPC Flow Log Errors: Alert if > 100/min
- NAT Gateway Errors: Alert if > 0
- RDS Failover: Alert immediately
- AZ Health: Monitor all AZs
```

### Alert Routing

```
P1 (Critical):
├─ PagerDuty escalation
├─ Slack @oncall
├─ Phone call (on-call engineer)
└─ Email to managers

P2 (Warning):
├─ Slack #alerts
├─ PagerDuty (non-escalating)
└─ Email digest

P3 (Info):
└─ Slack #ops-info
```

---

## Recovery Procedures

### RDS Recovery from Backup

```bash
#!/bin/bash
# Restore RDS from automated backup

# List available backups
aws rds describe-db-snapshots \
  --db-instance-identifier banking-prod-postgres \
  --query 'DBSnapshots[*].[DBSnapshotIdentifier,SnapshotCreateTime]' \
  --output table

# Restore from snapshot
aws rds restore-db-instance-from-db-snapshot \
  --db-instance-identifier banking-prod-postgres-restored \
  --db-snapshot-identifier banking-prod-postgres-2024-05-10-020000 \
  --db-instance-class db.r5.2xlarge \
  --multi-az \
  --storage-encrypted \
  --kms-key-id arn:aws:kms:us-east-1:123456789012:key/12345678

# Wait for restore
aws rds wait db-instance-available \
  --db-instance-identifier banking-prod-postgres-restored

# Promote restored instance
aws rds modify-db-instance \
  --db-instance-identifier banking-prod-postgres-restored \
  --apply-immediately

# Update Route53 records
aws route53 change-resource-record-sets \
  --hosted-zone-id Z12345EXAMPLE \
  --change-batch file://update-dns.json
```

### Kubernetes Cluster Recovery

```bash
#!/bin/bash
# Recover Kubernetes manifests and state

# Restore from S3
aws s3 cp s3://banking-prod-backups-123456789012/k8s-backups/latest/ . --recursive

# Apply manifests
kubectl apply -f namespaces/
kubectl apply -f configmaps/
kubectl apply -f secrets/
kubectl apply -f deployments/
kubectl apply -f services/
kubectl apply -f ingress/

# Wait for deployments
kubectl wait --for=condition=available deployment \
  --all \
  -n banking-prod \
  --timeout=600s

# Verify health
kubectl get all -n banking-prod
kubectl logs -n banking-prod -l app=transaction-service --tail=50
```

### ElastiCache Recovery

```bash
# Create ElastiCache cluster from snapshot
aws elasticache create-cache-cluster \
  --cache-cluster-id banking-prod-redis-recovered \
  --replication-group-id banking-prod-redis-recovered \
  --snapshot-name banking-prod-redis-snapshot-20240510 \
  --cache-node-type cache.r6g.xlarge \
  --region us-west-2

# Wait for cluster
aws elasticache wait cache-cluster-available \
  --cache-cluster-id banking-prod-redis-recovered

# Update application connection strings
kubectl set env deployment/transaction-service \
  REDIS_URL=redis://banking-prod-redis-recovered.12345.ng.0001.usw2.cache.amazonaws.com:6379 \
  -n banking-prod
```

---

## Post-Disaster Procedures

### 1. Incident Documentation
- [ ] Document timeline of events
- [ ] Identify root cause
- [ ] List affected services
- [ ] Quantify impact (users, transactions, revenue)
- [ ] Document response actions

### 2. Data Consistency Check
```bash
# Verify data integrity
psql -h rds-endpoint -U pgadmin -d bankingdb << EOF
  -- Check for inconsistencies
  SELECT COUNT(*) as inconsistent_records 
  FROM transactions 
  WHERE created_at > (NOW() - INTERVAL '1 hour')
  AND status NOT IN ('COMPLETED', 'FAILED', 'PENDING');
  
  -- Verify replication
  SELECT 
    database,
    pg_last_wal_receive_lsn(),
    pg_last_wal_replay_lsn();
EOF
```

### 3. Performance Baseline
```
Capture baseline metrics post-recovery:
- Request latency (p50, p95, p99)
- Error rate
- Throughput (requests/sec)
- CPU utilization
- Memory utilization
- Disk I/O
- Network bandwidth

Compare with pre-incident baseline
```

### 4. Lessons Learned Meeting (24-48 hours)
- [ ] Review incident timeline
- [ ] Identify contributing factors
- [ ] Document action items
- [ ] Update procedures
- [ ] Schedule follow-up training
- [ ] Communicate findings to team

---

## Disaster Recovery Contacts

**On-Call Rotation:**
- Primary: [Name] - [Phone]
- Secondary: [Name] - [Phone]
- Escalation: [Manager] - [Phone]

**Emergency Contacts:**
- AWS TAM: [Email] / [Phone]
- Cloud Provider Support: 1-800-XXX-XXXX
- Security Team Lead: [Email]
- CTO: [Email]

---

**Document Version**: 1.0
**Last Updated**: May 2026
**Next Review**: August 2026
**Status**: Production Ready
