# Production Troubleshooting Guide

## Quick Diagnostic Commands

```bash
# Cluster health check
kubectl get nodes -o wide
kubectl top nodes
kubectl get pods -n banking-prod -o wide
kubectl describe node <node-name>

# Pod troubleshooting
kubectl describe pod <pod-name> -n banking-prod
kubectl logs <pod-name> -n banking-prod --tail=100
kubectl exec -it <pod-name> -n banking-prod -- /bin/bash

# Service debugging
kubectl get svc -n banking-prod
kubectl describe svc <service-name> -n banking-prod
kubectl get endpoints <service-name> -n banking-prod

# Resource usage
kubectl top pods -n banking-prod --sort-by=memory
kubectl top pods -n banking-prod --sort-by=cpu

# Events
kubectl get events -n banking-prod --sort-by='.lastTimestamp'
kubectl get events -n banking-prod --field-selector involvedObject.kind=Pod
```

---

## Common Issues & Solutions

### Issue 1: Pods Not Starting (ImagePullBackOff)

**Symptoms:**
```
NAME                           READY   STATUS             RESTARTS   AGE
transaction-service-deploy...  0/1     ImagePullBackOff   0          2m
```

**Diagnosis:**
```bash
kubectl describe pod transaction-service-xxx -n banking-prod
# Look for: Failed to pull image
```

**Solutions:**

**A. ECR Authentication Issue**
```bash
# Check ECR login
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin 123456789012.dkr.ecr.us-east-1.amazonaws.com

# Check imagePullSecrets in deployment
kubectl get secret -n banking-prod | grep docker

# Create image pull secret if missing
kubectl create secret docker-registry ecr-secret \
  --docker-server=123456789012.dkr.ecr.us-east-1.amazonaws.com \
  --docker-username=AWS \
  --docker-password=$(aws ecr get-login-password --region us-east-1) \
  -n banking-prod
```

**B. Image Does Not Exist**
```bash
# Check ECR repositories
aws ecr describe-repositories

# List images in repository
aws ecr describe-images --repository-name transaction-service

# Push image if missing
docker build -t transaction-service:v1.0.0 .
docker tag transaction-service:v1.0.0 \
  123456789012.dkr.ecr.us-east-1.amazonaws.com/transaction-service:v1.0.0
docker push 123456789012.dkr.ecr.us-east-1.amazonaws.com/transaction-service:v1.0.0
```

---

### Issue 2: Pods Pending (Not Enough Resources)

**Symptoms:**
```
NAME                           READY   STATUS    RESTARTS   AGE
transaction-service-deploy...  0/1     Pending   0          5m
```

**Diagnosis:**
```bash
kubectl describe pod transaction-service-xxx -n banking-prod
# Look for: "Insufficient cpu", "Insufficient memory"

# Check node resources
kubectl describe nodes | grep -A 5 "Allocated resources"

# Check Pod requests
kubectl get pod transaction-service-xxx -n banking-prod -o yaml | \
  grep -A 5 "resources:"
```

**Solutions:**

**A. Reduce Pod Resource Requests**
```yaml
# Update deployment
resources:
  requests:
    cpu: 250m        # Reduced from 500m
    memory: 256Mi    # Reduced from 512Mi
  limits:
    cpu: 500m
    memory: 512Mi
```

**B. Scale Up Cluster**
```bash
# Check autoscaler configuration
kubectl describe configmap cluster-autoscaler-priority-expander -n kube-system

# Manually scale if needed
aws eks update-nodegroup-config \
  --cluster-name banking-platform-prod-eks \
  --nodegroup-name primary \
  --scaling-config minSize=3,maxSize=20,desiredSize=8 \
  --region us-east-1

# Wait for nodes to join cluster
kubectl get nodes -w
```

**C. Add More Node Types**
```bash
# Create new node group with different instance type
aws eks create-nodegroup \
  --cluster-name banking-platform-prod-eks \
  --nodegroup-name secondary \
  --scaling-config minSize=2,maxSize=10,desiredSize=3 \
  --subnets subnet-xxxx subnet-yyyy \
  --instance-types t3.2xlarge m5.2xlarge
```

---

### Issue 3: High Pod CPU Usage

**Symptoms:**
```bash
kubectl top pods -n banking-prod --sort-by=cpu
# transaction-service-xxx    1800m / 1000m (150% over limit)
```

**Diagnosis:**
```bash
# Check resource limits
kubectl get pod transaction-service-xxx -n banking-prod -o yaml | grep -A 10 limits

# Check throttling
kubectl get pod transaction-service-xxx -n banking-prod -o json | \
  jq '.spec.containers[0].resources'

# Check metrics
kubectl top pods -n banking-prod --containers

# Check node metrics
kubectl top nodes
```

**Solutions:**

**A. Increase Resource Limits**
```yaml
resources:
  requests:
    cpu: 1000m
  limits:
    cpu: 2000m     # Doubled from 1000m
```

**B. Add More Replicas (Scale Out)**
```bash
kubectl scale deployment transaction-service \
  --replicas=5 \
  -n banking-prod

# Verify
kubectl rollout status deployment/transaction-service -n banking-prod
```

**C. Optimize Application Code**
```bash
# Profile application
kubectl exec transaction-service-xxx -n banking-prod -- \
  node --prof app.js

# Analyze profile
# Fix performance bottlenecks
# Redeploy with new image
```

**D. Increase HPA Limits**
```yaml
autoscaling:
  maxReplicas: 15  # Increased from 10
  targetCPUUtilization: 60  # Lowered from 70
```

---

### Issue 4: Database Connection Pool Exhausted

**Symptoms:**
```
Error: FATAL: sorry, too many clients already
```

**Diagnosis:**
```bash
# Check active connections
PGPASSWORD=$DB_PASS psql -h rds-endpoint -U pgadmin -d bankingdb << EOF
SELECT count(*) FROM pg_stat_activity;
SELECT * FROM pg_stat_activity WHERE state = 'active';
EOF

# Check max connections setting
aws rds describe-db-parameters \
  --db-parameter-group-name banking-prod-params \
  --query 'Parameters[?ParameterName==`max_connections`]'

# Check connection pooler stats
kubectl exec -it pgbouncer-pod -n banking-prod -- \
  psql -U pgbouncer -d pgbouncer -c "SHOW CLIENTS;"
```

**Solutions:**

**A. Increase max_connections**
```bash
# Modify parameter group
aws rds modify-db-parameter-group \
  --db-parameter-group-name banking-prod-params \
  --parameters "ParameterName=max_connections,ParameterValue=1000,ApplyMethod=immediate"

# Restart database (if required)
aws rds reboot-db-instance \
  --db-instance-identifier banking-prod-postgres
```

**B. Add Connection Pooling**
```bash
# Deploy PgBouncer as sidecar
kubectl set env deployment/transaction-service \
  DATABASE_URL="postgresql://user:pass@pgbouncer:6432/db" \
  -n banking-prod
```

**C. Reduce Connection Wait Time**
```bash
# Update application connection pool
# In Node.js:
const pool = new Pool({
  max: 20,           # Reduce from 50
  min: 5,
  idleTimeoutMillis: 30000,
  connectionTimeoutMillis: 2000,
})
```

---

### Issue 5: RDS Replication Lag

**Symptoms:**
```
Read queries showing stale data
Replication lag > 10 seconds
```

**Diagnosis:**
```bash
# Check replication lag
PGPASSWORD=$DB_PASS psql -h rds-endpoint -U pgadmin -d bankingdb << EOF
SELECT pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn();
SELECT EXTRACT(EPOCH FROM (NOW() - pg_last_xact_replay_timestamp()));
EOF

# Check RDS metrics
aws cloudwatch get-metric-statistics \
  --namespace AWS/RDS \
  --metric-name AuroraBinlogReplicaLag \
  --dimensions Name=DBInstanceIdentifier,Value=banking-prod-postgres \
  --start-time 2024-05-10T10:00:00Z \
  --end-time 2024-05-10T11:00:00Z \
  --period 60 \
  --statistics Average
```

**Solutions:**

**A. Increase RDS Instance Size**
```bash
aws rds modify-db-instance \
  --db-instance-identifier banking-prod-postgres \
  --db-instance-class db.r5.4xlarge \
  --apply-immediately
```

**B. Optimize Slow Queries**
```bash
# Find slow queries
PGPASSWORD=$DB_PASS psql -h rds-endpoint -U pgadmin -d bankingdb << EOF
SELECT query, calls, mean_time, max_time 
FROM pg_stat_statements 
WHERE query NOT LIKE '%pg_stat_statements%'
ORDER BY mean_time DESC 
LIMIT 10;
EOF

# Add indexes for top queries
CREATE INDEX idx_transactions_user_created 
ON transactions (user_id, created_at DESC);
```

**C. Reduce Write Load**
```bash
# Use read replicas for read-heavy queries
# Batch write operations
# Archive old data
```

---

### Issue 6: Pod Crash Loop (CrashLoopBackOff)

**Symptoms:**
```
transaction-service-xxx  0/1  CrashLoopBackOff  5    5m
```

**Diagnosis:**
```bash
# Check pod logs
kubectl logs transaction-service-xxx -n banking-prod
kubectl logs transaction-service-xxx -n banking-prod --previous

# Check pod events
kubectl describe pod transaction-service-xxx -n banking-prod

# Check memory dumps (if OOM)
kubectl describe pod transaction-service-xxx -n banking-prod | grep -i oom

# Check startup failures
kubectl logs transaction-service-xxx -n banking-prod --tail=50 | tail -20
```

**Solutions:**

**A. Fix Application Error**
```bash
# Review logs for error message
# Fix bug in application code
# Build new image
# Push to ECR
# Update deployment
kubectl set image deployment/transaction-service \
  transaction-service=123456789012.dkr.ecr.us-east-1.amazonaws.com/transaction-service:v1.0.1 \
  -n banking-prod
```

**B. Increase Startup Time**
```yaml
startupProbe:
  initialDelaySeconds: 0
  periodSeconds: 10
  failureThreshold: 30  # 300 seconds total

readinessProbe:
  initialDelaySeconds: 30  # Wait for startup
```

**C. Fix Environment/Dependencies**
```bash
# Check missing environment variables
kubectl get secret transaction-service-secrets -n banking-prod -o yaml

# Check config maps
kubectl get configmap transaction-service-config -n banking-prod -o yaml

# Check database connectivity
kubectl run debug-pod --image=busybox -n banking-prod -- \
  sh -c "nc -zv banking-prod-postgres.c9akciq32.us-east-1.rds.amazonaws.com 5432"
```

---

### Issue 7: SSL/TLS Certificate Issues

**Symptoms:**
```
Error: certificate has expired
Error: certificate verification failed
```

**Diagnosis:**
```bash
# Check certificate expiration
aws acm describe-certificate \
  --certificate-arn arn:aws:acm:us-east-1:123456789012:certificate/12345678

# Check cert in pod
kubectl exec -it pod-name -n banking-prod -- \
  openssl s_client -connect localhost:443

# Check ALB certificate
aws elbv2 describe-listener-certificates \
  --listener-arn arn:aws:elasticloadbalancing:...
```

**Solutions:**

**A. Renew Certificate (ACM)**
```bash
# AWS automatically renews ACM certificates
# Verify renewal
aws acm describe-certificate \
  --certificate-arn arn:aws:acm:us-east-1:123456789012:certificate/12345678 \
  --query 'Certificate.RenewalEligibility'
```

**B. Update in ALB**
```bash
# List listeners
aws elbv2 describe-listeners \
  --load-balancer-arn arn:aws:elasticloadbalancing:...

# Update certificate
aws elbv2 modify-listener \
  --listener-arn arn:aws:elasticloadbalancing:...us-east-1:... \
  --certificates CertificateArn=arn:aws:acm:us-east-1:...:certificate/new-id
```

---

### Issue 8: Elasticsearch/ELK Not Receiving Logs

**Symptoms:**
```
No logs in Kibana
Fluent-bit failing
```

**Diagnosis:**
```bash
# Check Fluent-bit status
kubectl get pod -n logging -l app=fluent-bit
kubectl logs -n logging -l app=fluent-bit --tail=100

# Check Elasticsearch
curl -X GET "elasticsearch:9200/_cluster/health?pretty"
curl -X GET "elasticsearch:9200/_cat/indices?pretty"

# Check network connectivity
kubectl run debug-pod --image=curlimages/curl -n logging -- \
  curl elasticsearch:9200/_health
```

**Solutions:**

**A. Check Fluent-bit Configuration**
```bash
kubectl get configmap fluent-bit-config -n logging -o yaml | grep -A 20 "\[OUTPUT\]"

# Restart Fluent-bit
kubectl rollout restart daemonset/fluent-bit -n logging
```

**B. Verify Elasticsearch Health**
```bash
# Check disk space
curl -X GET "elasticsearch:9200/_cat/allocation?pretty"

# Check nodes
curl -X GET "elasticsearch:9200/_cat/nodes?pretty"

# Increase storage if needed
kubectl patch pvc elasticsearch-data -n logging \
  -p '{"spec":{"resources":{"requests":{"storage":"500Gi"}}}}'
```

---

## Performance Optimization

### When Application is Slow

```bash
# Step 1: Identify bottleneck
kubectl top pods -n banking-prod --sort-by=cpu
kubectl top pods -n banking-prod --sort-by=memory
kubectl top nodes

# Step 2: Check database
psql -h rds-endpoint << EOF
SELECT pg_stat_statements.query, pg_stat_statements.mean_time 
FROM pg_stat_statements 
ORDER BY mean_time DESC LIMIT 10;
EOF

# Step 3: Check cache hit ratio
redis-cli INFO stats | grep hit

# Step 4: Check network
kubectl describe node <node> | grep "Network"

# Step 5: Optimize
# - Add database indexes
# - Scale pods/nodes
# - Optimize code
# - Increase cache TTL
```

---

## Rollback Procedure

```bash
# View deployment history
kubectl rollout history deployment/transaction-service -n banking-prod

# Rollback to previous version
kubectl rollout undo deployment/transaction-service -n banking-prod

# Rollback to specific revision
kubectl rollout undo deployment/transaction-service -n banking-prod --to-revision=2

# Verify rollback
kubectl rollout status deployment/transaction-service -n banking-prod
kubectl get pods -n banking-prod
```

---

**Document Version**: 1.0
**Last Updated**: May 2026
**Status**: Production Ready
