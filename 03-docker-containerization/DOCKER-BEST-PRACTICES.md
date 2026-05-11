# Docker Best Practices & Image Tagging Strategy

## Image Tagging Strategy

### Tag Format
```
registry/repository:tag

Example:
AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/transaction-service:v1.2.3
AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/transaction-service:latest
AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/transaction-service:dev-branch-main
AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/transaction-service:staging-2024-05-10
AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/transaction-service:prod-2024-05-10
```

### Tagging Convention

**1. Development Branch**
```
Format: dev-{branch-name}-{short-sha}
Example: dev-feature-auth-abc1234
Purpose: Testing in dev environment
Retention: 7 days
```

**2. Staging Branch**
```
Format: staging-{date}-{time}-{short-sha}
Example: staging-2024-05-10-153022-def5678
Purpose: Testing in staging environment
Retention: 30 days
```

**3. Production Release**
```
Format: v{MAJOR}.{MINOR}.{PATCH}
Example: v1.2.3
Purpose: Production deployment
Retention: 1 year (keep all versions)
```

**4. Latest Stable**
```
Format: latest
Purpose: Production current version
Retention: Always (points to latest v*.*.*)
```

**5. Hotfix Release**
```
Format: v{MAJOR}.{MINOR}.{PATCH}-hotfix{N}
Example: v1.2.4-hotfix1
Purpose: Production bug fixes
Retention: 1 year
```

### ECR Lifecycle Policy

```json
{
  "rules": [
    {
      "rulePriority": 1,
      "description": "Keep last 50 dev images, expire older than 7 days",
      "selection": {
        "tagStatus": "tagged",
        "tagPrefixList": ["dev-"],
        "countType": "imageCountMoreThan",
        "countNumber": 50,
        "countUnit": "days"
      },
      "action": {
        "type": "expire"
      }
    },
    {
      "rulePriority": 2,
      "description": "Keep last 30 staging images, expire older than 30 days",
      "selection": {
        "tagStatus": "tagged",
        "tagPrefixList": ["staging-"],
        "countType": "imageDayCountMoreThan",
        "countNumber": 30
      },
      "action": {
        "type": "expire"
      }
    },
    {
      "rulePriority": 3,
      "description": "Keep all production images with semantic versioning",
      "selection": {
        "tagStatus": "tagged",
        "tagPrefixList": ["v"],
        "countType": "imageCountMoreThan",
        "countNumber": 100
      },
      "action": {
        "type": "expire"
      }
    },
    {
      "rulePriority": 4,
      "description": "Delete untagged images after 30 days",
      "selection": {
        "tagStatus": "untagged",
        "countType": "imageDayCountMoreThan",
        "countNumber": 30
      },
      "action": {
        "type": "expire"
      }
    }
  ]
}
```

---

## Docker Security Best Practices

### 1. Image Hardening

```dockerfile
# Use minimal base images
FROM node:18-alpine3.18

# Scan for vulnerabilities
RUN apk add --no-cache dumb-init

# Remove unnecessary packages
RUN apk del --no-cache apk-tools alpine-keys

# No root user
USER nodejs:nodejs

# Read-only filesystem (where possible)
RUN chmod 555 /app
```

### 2. Build-Time Security

```dockerfile
# Pin specific versions
FROM node:18.17.1-alpine3.18

# No secrets in build
ARG BUILD_DATE
ARG VCS_REF
ARG VERSION=1.0.0

# Use .dockerignore to exclude sensitive files
# .git
# .env
# secrets/
# tests/
# credentials
```

### 3. Runtime Security

```dockerfile
# Never run as root
RUN adduser -S appuser && \
    chown -R appuser:appuser /app
USER appuser:appuser

# Set resource limits
WORKDIR /app
ENV NODE_ENV=production

# Minimal attack surface
RUN apk del --no-cache gcc g++ make
```

### 4. Health Checks

```dockerfile
HEALTHCHECK --interval=30s --timeout=10s --start-period=40s --retries=3 \
    CMD wget --quiet --tries=1 --spider http://localhost:3000/health || exit 1
```

---

## Building & Pushing to ECR

### Build Command

```bash
# Development image
docker build \
  --tag transaction-service:dev-main-$(git rev-parse --short HEAD) \
  --build-arg BUILD_DATE=$(date -u +'%Y-%m-%dT%H:%M:%SZ') \
  --build-arg VCS_REF=$(git rev-parse --short HEAD) \
  --file Dockerfile \
  .

# Production image
docker build \
  --tag transaction-service:v1.2.3 \
  --tag transaction-service:latest \
  --build-arg BUILD_DATE=$(date -u +'%Y-%m-%dT%H:%M:%SZ') \
  --build-arg VCS_REF=v1.2.3 \
  --file Dockerfile \
  .
```

### Push to ECR

```bash
# Login to ECR
AWS_ACCOUNT_ID=123456789012
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin \
  $AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com

# Tag image for ECR
docker tag transaction-service:v1.2.3 \
  $AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/transaction-service:v1.2.3

# Push to ECR
docker push \
  $AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/transaction-service:v1.2.3

# Push with multiple tags
docker push \
  $AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/transaction-service:latest
```

---

## Image Scanning

### Trivy Vulnerability Scanning

```bash
# Scan local image
trivy image transaction-service:v1.2.3

# Scan with specific severity
trivy image --severity HIGH,CRITICAL transaction-service:v1.2.3

# Generate JSON report
trivy image --format json --output report.json transaction-service:v1.2.3

# Fail if critical vulnerabilities found
trivy image --exit-code 1 --severity CRITICAL transaction-service:v1.2.3
```

### ECR Image Scanning

```bash
# Push to ECR and scan
aws ecr put-image-scan-findings \
  --repository-name transaction-service \
  --image-id imageTag=v1.2.3

# Get scan results
aws ecr describe-image-scan-findings \
  --repository-name transaction-service \
  --image-id imageTag=v1.2.3
```

---

## Multi-Architecture Build

```bash
# Enable buildx for multi-platform builds
docker buildx create --name multiarch
docker buildx use multiarch

# Build for multiple architectures
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  --tag transaction-service:v1.2.3 \
  --push \
  .
```

---

## Size Optimization

### Image Size Analysis

```bash
# Check image size
docker images transaction-service:v1.2.3

# Analyze layers
docker history transaction-service:v1.2.3

# Total size should be < 200MB for Node.js app
REPOSITORY       TAG       SIZE
transaction-svc  v1.2.3    185MB
```

### Optimization Techniques

1. **Multi-stage builds**: Reduce final image size by 50%+
2. **Alpine Linux**: Use alpine base instead of debian/ubuntu
3. **Minimal dependencies**: Only install what's needed
4. **Layer caching**: Order Dockerfile for best cache hits

---

## Running Containers Locally

### Development

```bash
docker run -it \
  --env NODE_ENV=development \
  --env DATABASE_URL=postgresql://localhost/dev \
  --port 3000:3000 \
  --name transaction-service-dev \
  transaction-service:latest
```

### Testing

```bash
docker run \
  --env NODE_ENV=test \
  --volume $(pwd):/app \
  transaction-service:latest \
  npm test
```

### Production (Simulation)

```bash
docker run -d \
  --env NODE_ENV=production \
  --env LOG_LEVEL=info \
  --port 3000:3000 \
  --name transaction-service-prod \
  --restart unless-stopped \
  --memory 1g \
  --cpus 2 \
  transaction-service:v1.2.3
```

---

## Security Scanning in CI/CD

### GitHub Actions Example

```yaml
name: Docker Security Scan

on: [push, pull_request]

jobs:
  scan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      
      - name: Build Docker image
        run: docker build -t transaction-service:test .
      
      - name: Run Trivy scan
        uses: aquasec/trivy-action@master
        with:
          image-ref: transaction-service:test
          format: 'sarif'
          output: 'trivy-results.sarif'
      
      - name: Upload Trivy results
        uses: github/codeql-action/upload-sarif@v2
        with:
          sarif_file: 'trivy-results.sarif'
      
      - name: Fail if critical vulnerabilities
        run: |
          docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
            aquasec/trivy:latest image --exit-code 1 \
            --severity CRITICAL transaction-service:test
```

---

## Deployment Checklist

- [ ] Image built successfully
- [ ] Image scanned for vulnerabilities (no critical)
- [ ] Image tagged correctly
- [ ] Image pushed to ECR
- [ ] Image runs locally without errors
- [ ] Health checks pass
- [ ] Resource limits defined
- [ ] Non-root user configured
- [ ] Environment variables validated
- [ ] Secret injection tested
- [ ] Logs collected properly
- [ ] Performance baseline established

---

**Document Version**: 1.0
**Last Updated**: May 2026
**Status**: Production Ready
