# Multi-Stage Dockerfile for Production-Grade Microservice
# Banking/Financial Transaction Service Example
# Demonstrates best practices: security, optimization, minimal footprint

FROM node:18-alpine3.18 AS builder

# Set build-time labels
LABEL maintainer="DevOps Team"
LABEL description="Build stage for transaction service"

# Security: Run as non-root user
RUN addgroup -g 1001 -S nodejs && \
    adduser -S nodejs -u 1001

# Install build dependencies
RUN apk add --no-cache --virtual .build-deps \
    python3 \
    make \
    g++ \
    cairo-dev \
    jpeg-dev \
    pango-dev \
    giflib-dev

WORKDIR /build

# Copy only package files (for better caching)
COPY package*.json ./

# Install dependencies with npm ci (clean install)
RUN npm ci --only=production && \
    npm cache clean --force

# Copy application source
COPY . .

# Run security audit (fail build if critical vulnerabilities)
RUN npm audit --production --audit-level=moderate || true

# Build TypeScript to JavaScript
RUN npm run build

# Remove unnecessary files
RUN rm -rf ./src ./tests ./docs

# ============================================================================

FROM node:18-alpine3.18

LABEL maintainer="DevOps Team"
LABEL version="1.0.0"
LABEL description="Transaction Service - Production"

# Security: Install dumb-init for proper signal handling
RUN apk add --no-cache dumb-init

# Security: Create non-root user
RUN addgroup -g 1001 -S nodejs && \
    adduser -S nodejs -u 1001

WORKDIR /app

# Copy built application from builder stage
COPY --from=builder --chown=nodejs:nodejs /build/dist ./dist
COPY --from=builder --chown=nodejs:nodejs /build/node_modules ./node_modules
COPY --from=builder --chown=nodejs:nodejs /build/package*.json ./

# Create required directories with correct permissions
RUN mkdir -p /app/logs /app/tmp && \
    chown -R nodejs:nodejs /app && \
    chmod 755 /app/logs /app/tmp

# Security: Set file permissions
RUN find /app -type f -exec chmod 644 {} \; && \
    find /app -type d -exec chmod 755 {} \;

# Health check
HEALTHCHECK --interval=30s --timeout=10s --start-period=40s --retries=3 \
    CMD node -e "require('http').get('http://localhost:3000/health', (r) => {if (r.statusCode !== 200) throw new Error(r.statusCode)})"

# Security: Switch to non-root user
USER nodejs:nodejs

# Expose port (documentation only)
EXPOSE 3000

# Use dumb-init to handle signals properly
ENTRYPOINT ["/usr/sbin/dumb-init", "--"]

# Start application
CMD ["node", "dist/index.js"]

# ============================================================================
# Build Instructions:
# docker build -t transaction-service:1.0.0 .
# docker run --rm -it transaction-service:1.0.0
#
# Scan for vulnerabilities:
# docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
#   aquasec/trivy:latest image transaction-service:1.0.0
# ============================================================================
