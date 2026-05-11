# Common Architecture Interview Questions & Answers

## Table of Contents
1. [General Architecture](#general-architecture)
2. [AWS Specific](#aws-specific)
3. [Kubernetes & Containers](#kubernetes--containers)
4. [CI/CD & DevOps](#cicd--devops)
5. [Security & Compliance](#security--compliance)
6. [Performance & Scalability](#performance--scalability)
7. [Troubleshooting](#troubleshooting)

---

## General Architecture

### Q1: Design a scalable e-commerce platform for 1 million concurrent users

**Answer Structure:**

**Frontend Layer:**
- CloudFront CDN for global distribution
- S3 for static content
- DDoS protection with AWS Shield/WAF

**Application Layer:**
- EKS cluster with auto-scaling
- Horizontal Pod Autoscaler (HPA)
- Load Balancer (ALB/NLB)
- Multi-AZ deployment

**Data Layer:**
- RDS PostgreSQL with read replicas
- ElastiCache for session/cache
- DynamoDB for hot data
- S3 for object storage

**Backup & DR:**
- Multi-region replication
- Automated backups (15-min RPO)
- RTO: 1 hour
- Regular DR drills

**Key Metrics:**
- 1M concurrent users = ~100,000 req/sec
- Average response time: < 200ms
- Cache hit ratio: > 90%
- Database connection pool: 500-1000

### Q2: How would you handle database migrations with zero downtime?

**Answer:**

**Phase 1: Preparation (No downtime)**
```
Old Schema: users(id, name, email)
New Schema: users(id, name, email, created_at)

1. Add new column with DEFAULT value
   ALTER TABLE users ADD COLUMN created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP;
   
2. Create shadow table (parallel writes)
   CREATE TABLE users_new AS SELECT * FROM users;
   
3. Set up triggers for dual-writes
   UPDATE application code to write to both tables
```

**Phase 2: Backfill (No downtime)**
```
1. Backfill new column in batches
   - Small batches to avoid locking
   - Monitor replication lag
   - Run during low-traffic hours
   
2. Verify data consistency
   - Row count match
   - Data comparison
   - Integrity checks
```

**Phase 3: Cutover (Minimal downtime: 1-5 seconds)**
```
1. Final sync of remaining rows
2. Switch application code to use new schema
3. Rollback procedure ready
4. Verify success
5. Cleanup old table
```

**Prevention Strategies:**
- Read replicas for backfill queries
- Connection pooling to minimize impact
- Canary deployment for code changes
- Automated rollback on errors

### Q3: Design for 50-60% cost reduction in cloud infrastructure

**Answer:**

**Compute Optimization (40% savings):**
```
1. Reserved Instances: 30% discount
   - 1-year commitment: 30%
   - 3-year commitment: 60%
   - Apply to steady-state workloads

2. Spot Instances: 70% discount
   - Non-critical workloads
   - Batch jobs
   - CI/CD pipelines
   - Acceptable for 30% of capacity

3. Right-sizing:
   - Analyze actual utilization
   - Downsize oversized instances
   - Expected savings: 20-30%

4. Mixed strategy:
   - 50% Reserved
   - 30% Spot
   - 20% On-Demand
```

**Storage Optimization (20% savings):**
```
1. Storage class transitions
   - Hot: gp3 (30% cheaper than gp2)
   - Warm: st1 (cheaper for sequential access)
   - Cold: S3 Glacier (90% cheaper)

2. Data lifecycle policies
   - Logs: Glacier after 30 days
   - Archives: Deep Archive after 1 year

3. Database optimization
   - Aurora serverless for variable loads
   - S3 for long-term cold data
   - DynamoDB on-demand pricing (if variable)
```

**Network Optimization (15% savings):**
```
1. NAT Gateway: $32/month per AZ
   - Consolidate to single NAT (non-prod)
   - VPC endpoints for AWS services

2. Data transfer:
   - Minimize cross-AZ transfers
   - Use VPC endpoints (free)
   - CloudFront for external traffic

3. Load Balancer:
   - Network Load Balancer (NLB) if cheaper
   - Consolidate multiple ALBs
```

**Implementation Approach:**
```
Month 1: Quick wins (15% savings)
├─ Right-size instances
├─ Enable Reserved Instances
└─ Switch to gp3

Month 2-3: Structural changes (30% savings)
├─ Implement spot instances
├─ Archive old data
└─ Optimize network

Month 4+: Advanced optimization (50%+ savings)
├─ Reserved capacity planning
├─ Serverless where applicable
└─ Continuous monitoring
```

---

## AWS Specific

### Q4: Explain RDS Multi-AZ vs Read Replicas

**Answer:**

**RDS Multi-AZ (Synchronous):**
```
Primary (AZ-A)  ←→ Standby (AZ-B)  ← Synchronous replication
  ↓ (writes)
Application ← (reads & writes)

Benefits:
├─ Automatic failover (1-2 min)
├─ Zero data loss (RPO = 0)
├─ High availability
└─ Same instance class

Use Case: Production workloads requiring HA
Cost: 2x the instance cost
RTO: 1-2 minutes
```

**Read Replicas (Asynchronous):**
```
Primary (AZ-A)  ←→ Replica-1 (AZ-B)  ← Asynchronous
              ├→ Replica-2 (AZ-C)
              └→ Replica-N (us-west-2)

Benefits:
├─ Horizontal read scaling
├─ Lower latency (local replica)
├─ Cross-region DR
├─ Can be promoted to standalone

Use Case: Read-heavy workloads, DR
Cost: Per replica instance
RPO: 100ms-1sec (varies)
```

**Best Practice:**
```
Production Setup:
└─ Primary + Multi-AZ Standby (HA)
   └─ + Read Replicas in same AZ (scale reads)
   └─ + Read Replica in us-west-2 (DR)

Result:
- High Availability: Multi-AZ failover
- Read Scaling: Multiple replicas
- Disaster Recovery: Cross-region replica
- Data Locality: Reduced latency
```

### Q5: How to secure AWS infrastructure?

**Answer: Defense in Depth**

**Layer 1: Identity & Access**
```
├─ IAM Roles (least privilege)
├─ MFA for all users
├─ Cross-account roles
├─ Service roles with time limit
└─ Regular access reviews
```

**Layer 2: Network**
```
├─ VPC with public/private subnets
├─ Security Groups (stateful firewall)
├─ NACLs (stateless firewall)
├─ VPC Flow Logs (audit)
└─ VPN/PrivateLink for connectivity
```

**Layer 3: Data Protection**
```
├─ Encryption at rest (KMS)
├─ Encryption in transit (TLS 1.2+)
├─ Secrets Manager for credentials
├─ SSM Parameter Store for configs
└─ S3 Bucket encryption & versioning
```

**Layer 4: Application**
```
├─ WAF for web applications
├─ Shield for DDoS protection
├─ Rate limiting
├─ Input validation
└─ Secure headers
```

**Layer 5: Monitoring**
```
├─ CloudTrail for API audit
├─ CloudWatch for metrics/logs
├─ Config for compliance
├─ SecurityHub for findings
└─ GuardDuty for threat detection
```

**Implementation Checklist:**
```
Week 1: IAM & Access
├─ Remove root access keys
├─ Enable MFA
└─ Create cross-account roles

Week 2: Network Security
├─ Review security groups
├─ Enable VPC Flow Logs
└─ Configure NACLs

Week 3: Data Protection
├─ Enable S3 encryption
├─ Rotate secrets
└─ Enable RDS encryption

Week 4: Monitoring
├─ CloudTrail logging
├─ Config rules
└─ Set up alerts
```

---

## Kubernetes & Containers

### Q6: How to achieve zero-downtime deployment?

**Answer:**

**Strategy 1: Blue-Green Deployment (Recommended)**
```
Time  Blue (v1.0)       Green (v1.1)     Traffic
────────────────────────────────────────────────
0s    10 pods (100%)    Deploy (0%)      Blue
2m    10 pods (100%)    10 pods (0%)     Blue
5m    10 pods (100%)    10 pods (100%)   Blue
10m   0 pods (0%)       10 pods (100%)   Green
12m   Health checks pass, rollback ready

Advantages:
├─ Instant rollback
├─ Full resource for testing
├─ 100% traffic switch (atomic)
└─ Easy to verify

Disadvantages:
├─ 2x resource requirement
└─ Double infrastructure
```

**Strategy 2: Canary Deployment**
```
Phase 1: 5% Traffic
├─ New: 1 pod
├─ Old: 19 pods
└─ Monitor for errors

Phase 2: 25% Traffic
├─ New: 5 pods
├─ Old: 15 pods
└─ No errors, continue

Phase 3: 50% Traffic
├─ New: 10 pods
├─ Old: 10 pods
└─ Success, proceed

Phase 4: 100% Traffic
├─ New: 20 pods
└─ Complete migration

Duration: 30-60 minutes
Resource Usage: 1.5x during transition
Rollback: Simple (revert traffic)
```

**Kubernetes Configuration:**

```yaml
# RollingUpdate strategy (default)
spec:
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 1              # +1 pod
      maxUnavailable: 0        # No unavailable pods
  
  # Health checks
  readinessProbe:
    httpGet:
      path: /ready
    initialDelaySeconds: 10
    periodSeconds: 5
  
  # Pod disruption budget
  podDisruptionBudget:
    minAvailable: 2            # Always keep 2 pods
```

**Deployment Commands:**

```bash
# Check rollout status
kubectl rollout status deployment/transaction-service -n banking-prod

# Pause rollout if issues detected
kubectl rollout pause deployment/transaction-service -n banking-prod

# Resume rollout
kubectl rollout resume deployment/transaction-service -n banking-prod

# Rollback to previous version
kubectl rollout undo deployment/transaction-service -n banking-prod

# Rollback to specific version
kubectl rollout undo deployment/transaction-service -n banking-prod --to-revision=2
```

### Q7: How to handle persistent data in Kubernetes?

**Answer:**

**Storage Solutions by Use Case:**

**1. Temporary Data (EmptyDir)**
```yaml
volumes:
  - name: tmp
    emptyDir:
      sizeLimit: 1Gi
      medium: Memory  # Use memory for speed
```
Use: Cache, temporary files, build artifacts

**2. Configuration (ConfigMap)**
```yaml
configMap:
  name: app-config
  defaultMode: 0644
```
Use: Non-sensitive config, environment-specific settings

**3. Secrets**
```yaml
secret:
  secretName: db-credentials
  defaultMode: 0400
```
Use: Passwords, API keys, certificates

**4. Persistent Volumes (EBS)**
```yaml
volumeClaimTemplates:
  - metadata:
      name: data
    spec:
      accessModes: ["ReadWriteOnce"]
      storageClassName: ebs-gp3
      resources:
        requests:
          storage: 100Gi
```
Use: Databases, stateful services

**5. Shared Storage (EFS)**
```yaml
- name: shared
  nfs:
    server: efs-12345.efs.us-east-1.amazonaws.com
    path: "/"
```
Use: Shared logs, multi-pod access

**Data Persistence Pattern:**

```
Application → Local Cache (EmptyDir)
            ↓
          Memory (ElastiCache)
            ↓
    Persistent Volume (EBS)
            ↓
    Database (RDS)
            ↓
    Backup (S3 + Glacier)
```

---

## CI/CD & DevOps

### Q8: Design a CI/CD pipeline for 100+ deployments per day

**Answer:**

**Pipeline Stages:**

```
Commit → Build → Test → Security → Approve → Deploy → Monitor
  ↓        ↓       ↓        ↓         ↓        ↓       ↓
 5s      30s     2m      3m       Manual    5m      Ongoing

Parallelization:
├─ Unit tests (parallel)
├─ Integration tests (parallel)
├─ Security scans (parallel)
└─ Build artifacts (cached)
```

**Configuration:**

```yaml
# GitHub Actions - Optimized for speed
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      # Cache dependencies (critical for speed)
      - uses: actions/cache@v3
        with:
          path: ~/.npm
          key: ${{ runner.os }}-node-${{ hashFiles('package-lock.json') }}
      
      # Parallel tests
      - run: npm run test:unit & npm run test:integration & npm run lint
      
      # Build with Docker layer caching
      - uses: docker/build-push-action@v4
        with:
          cache-from: type=gha
          cache-to: type=gha,mode=max

  deploy:
    needs: build
    environment:
      name: ${{ github.ref == 'refs/heads/main' && 'production' || 'staging' }}
    steps:
      # Deploy only if manual approval
      - name: Wait for approval
        if: github.ref == 'refs/heads/main'
        run: # Manual approval required
      
      - name: Deploy to EKS
        run: |
          kubectl apply -f manifests/
          kubectl rollout status deployment/${{ github.event.repository.name }}
```

**Optimization Strategies:**

```
1. Build Caching
   ├─ Docker layer caching (50% faster)
   ├─ Dependency caching (30% faster)
   └─ Artifact caching (40% faster)

2. Parallelization
   ├─ Run tests in parallel (3-5x faster)
   ├─ Build multiple services (2-3x faster)
   └─ Parallel deployments (if safe)

3. Selective Testing
   ├─ Run affected tests only
   ├─ Skip tests for docs changes
   └─ Fail fast on syntax errors

4. Fast Rollback
   ├─ Keep previous image in ECR
   ├─ One-click rollback
   └─ < 5 second cutover

Result: 100+ deployments/day = ~1 deployment every 15 minutes
```

---

## Security & Compliance

### Q9: How to ensure GDPR/SOC2 compliance?

**Answer:**

**GDPR Requirements:**
```
1. Data Protection
   ├─ Encryption at rest (AES-256)
   ├─ Encryption in transit (TLS 1.2+)
   ├─ Data residency (EU data in EU)
   └─ Pseudonymization & anonymization

2. Access Control
   ├─ IAM least privilege
   ├─ MFA for sensitive operations
   ├─ Audit logging
   └─ Regular access reviews

3. Data Rights
   ├─ Right to access (data export)
   ├─ Right to be forgotten (data deletion)
   ├─ Right to rectification
   └─ Data portability

4. Breach Notification
   ├─ < 72 hours to authorities
   ├─ Documentation
   └─ Affected user notification
```

**SOC2 Controls:**

```
CC (Common Criteria):
├─ CC1: Organization & Management
│  ├─ Security policy documented
│  ├─ Risk assessment quarterly
│  └─ Change management process
│
├─ CC2: Communications
│  ├─ Security responsibilities assigned
│  ├─ Confidentiality agreements
│  └─ Security incident procedures
│
├─ CC3: Risk Management
│  ├─ Annual risk assessment
│  ├─ Backup & recovery testing
│  └─ Business continuity plan
│
└─ CC4: Monitoring
   ├─ System logging
   ├─ Access monitoring
   └─ Regular audits

A (Availability):
├─ Infrastructure redundancy
├─ Auto-scaling
├─ Regular DR testing (quarterly)
└─ Uptime monitoring (99.99% SLA)

C (Confidentiality):
├─ Encryption standards
├─ Access controls
├─ Data classification
└─ Secrets management

I (Integrity):
├─ Change management
├─ Code review process
├─ Testing requirements
└─ Audit logging

P (Processing Integrity):
├─ Application monitoring
├─ Error handling
├─ Input validation
└─ Data accuracy checks

PI (Confidentiality - PII):
├─ PII identification
├─ Access restrictions
├─ Encryption of PII
└─ Secure deletion
```

**Compliance Automation:**

```bash
# Terraform compliance checks
terraform validate
tflint --init
tflint

# Security scanning
trivy filesystem .
snyk code test
git-secrets --scan

# Compliance monitoring
aws config describe-compliance-by-config-rule
aws securityhub get-findings
aws fis create-experiment  # Chaos testing
```

---

## Performance & Scalability

### Q10: Optimize query performance for a database with 1TB of data

**Answer:**

**Analysis Phase:**
```sql
-- Find slow queries
SELECT query, calls, mean_time, max_time 
FROM pg_stat_statements 
ORDER BY mean_time DESC 
LIMIT 20;

-- Check missing indexes
SELECT schemaname, tablename, indexname 
FROM pg_indexes 
WHERE schemaname NOT IN ('pg_catalog', 'information_schema');

-- Analyze query plan
EXPLAIN ANALYZE SELECT * FROM transactions 
WHERE user_id = 123 AND created_at > NOW() - INTERVAL '7 days';
```

**Optimization Strategies:**

```
1. Indexing (80% of improvements)
   ├─ B-tree: Default, best for most cases
   ├─ Hash: Exact match queries
   ├─ GiST: Full-text search
   ├─ GIN: Full-text, arrays, JSONB
   └─ Composite: Multi-column queries
   
   Example:
   CREATE INDEX idx_transactions_user_created 
   ON transactions (user_id, created_at DESC);
   
   Impact: 100x faster for indexed queries

2. Query Optimization
   ├─ Use EXPLAIN ANALYZE
   ├─ Join optimization (avoid Cartesian products)
   ├─ Window functions (vs subqueries)
   ├─ Materialized views (for complex queries)
   └─ Query result caching
   
   Impact: 10-50x faster

3. Schema Optimization
   ├─ Normalize data (3NF)
   ├─ Partition large tables (by date, range)
   ├─ Archive old data
   ├─ Compression (for large columns)
   └─ Column types (BIGINT vs INT)
   
   Impact: 5-10x faster, reduced memory

4. Connection Pooling
   ├─ PgBouncer (lightweight)
   ├─ Connection limit: 500-1000
   ├─ Idle timeout: 5-10 minutes
   └─ Reserve connections for critical ops
   
   Impact: 3-5x concurrency increase

5. Read Replicas
   ├─ Read-heavy queries to replica
   ├─ Write to primary
   ├─ Connection pooling per replica
   └─ Local replica for latency
   
   Impact: Linear scaling with replicas
```

**Caching Strategy:**

```
Application Request
    ↓
Check L1 Cache (Application Memory) - 1ms
    ├─ Hit: Return (fast path)
    └─ Miss:
        ↓
    Check L2 Cache (Redis) - 5-10ms
        ├─ Hit: Return + update L1
        └─ Miss:
            ↓
        Query Database (100ms+)
            ↓
        Update Caches (L1 + L2)
            ↓
        Return to Client

Cache Invalidation:
├─ TTL-based (24 hours for stable data)
├─ Event-based (update on data change)
└─ Manual (admin invalidation)

Hit Ratio Goals:
├─ L1 Cache: 50-70%
├─ L2 Cache: 70-90%
└─ Overall: 85%+ cache hit
```

---

## Troubleshooting

### Q11: Application is slow, how to debug?

**Answer: Systematic Debugging Process**

**Step 1: Define the Problem (5 minutes)**
```
├─ When did it start?
├─ What percentage of users affected?
├─ Specific services or all services?
├─ Is it consistent or intermittent?
└─ Any recent changes?
```

**Step 2: Collect Metrics (5 minutes)**
```bash
# Application metrics
curl https://app-endpoint/metrics | grep -E "request_duration_seconds|http_requests_total"

# Infrastructure metrics
kubectl top nodes
kubectl top pods -n banking-prod

# Database metrics
aws cloudwatch get-metric-statistics \
  --namespace AWS/RDS \
  --metric-name DatabaseConnections \
  --start-time 2024-05-10T10:00:00Z \
  --end-time 2024-05-10T15:00:00Z \
  --period 300 \
  --statistics Average

# Network metrics
aws ec2 describe-network-interfaces --query "NetworkInterfaces[*].[NetworkInterfaceId,Association.PublicIp]"
```

**Step 3: Identify Bottleneck**

```
High Request Latency?
├─ Check: Application response time (logs)
├─ Check: Database query time (logs)
├─ Check: External API calls (traces)
└─ Solutions:
   ├─ Scale up replicas (HPA)
   ├─ Optimize queries (indexes)
   ├─ Increase cache TTL

High Database CPU?
├─ Cause: Slow queries, full table scans
├─ Solutions:
│  ├─ Add indexes
│  ├─ Optimize queries
│  ├─ Increase read replicas
│  └─ Scale up instance

High Memory Usage?
├─ Cause: Memory leak, cache bloat, connection pool
├─ Solutions:
│  ├─ Restart affected pods
│  ├─ Adjust JVM/Node heap
│  ├─ Clear old cache entries
│  └─ Connection pool tuning

High Disk I/O?
├─ Cause: Batch jobs, backups, logging
├─ Solutions:
│  ├─ Schedule during off-peak
│  ├─ Optimize write patterns
│  ├─ Compress logs
│  └─ Archive old data

High Network Latency?
├─ Cause: Cross-AZ traffic, congestion
├─ Solutions:
│  ├─ Use local replicas
│  ├─ Connection pooling
│  ├─ Data locality (co-locate services)
│  └─ Upgrade network
```

**Step 4: Implement Solution**

```bash
# Example: Slow query optimization
1. Identify slow query
   SELECT query, mean_time FROM pg_stat_statements 
   ORDER BY mean_time DESC LIMIT 1;

2. Analyze execution plan
   EXPLAIN ANALYZE SELECT ...;

3. Add index
   CREATE INDEX idx_new ON table (column);

4. Verify improvement
   EXPLAIN ANALYZE SELECT ...;  # Should be faster

5. Monitor
   kubectl logs deployment/transaction-service --tail=100
```

**Step 5: Prevent Recurrence**

```
├─ Add alerting (before users notice)
├─ Add capacity/performance tests
├─ Document in runbook
├─ Update monitoring dashboards
└─ Schedule regular performance reviews
```

---

**Document Version**: 1.0
**Last Updated**: May 2026
**Status**: Production Ready
