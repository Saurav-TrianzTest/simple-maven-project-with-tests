# AWS ECS Fargate Deployment Guide for jvdb-app

This guide provides comprehensive instructions for deploying the jvdb-app Spring Boot application to AWS ECS Fargate.

## Table of Contents

1. [Prerequisites](#prerequisites)
2. [Project Overview](#project-overview)
3. [Local Development Setup](#local-development-setup)
4. [AWS ECS Fargate Prerequisites](#aws-ecs-fargate-prerequisites)
5. [Build and Push Docker Image](#build-and-push-docker-image)
6. [ECS Fargate Deployment](#ecs-fargate-deployment)
7. [Verification and Testing](#verification-and-testing)
8. [Troubleshooting](#troubleshooting)
9. [Scaling and Management](#scaling-and-management)
10. [Security Best Practices](#security-best-practices)

## Prerequisites

### Required Software

- **Docker Desktop** (version 20.10 or later)
  - Download: https://www.docker.com/products/docker-desktop
  - Verify: `docker --version`

- **AWS CLI** (version 2.x)
  - Download: https://aws.amazon.com/cli/
  - Verify: `aws --version`
  - Configure: `aws configure`

- **Java 8 JDK** (for local development)
  - Download: https://adoptium.net/
  - Verify: `java -version`

- **Maven 3.6+** (for local builds)
  - Download: https://maven.apache.org/download.cgi
  - Verify: `mvn -version`

### AWS Account Requirements

- Active AWS account with appropriate permissions
- IAM user with programmatic access (access key and secret key)
- Permissions required:
  - ECS: Full access (create clusters, services, tasks)
  - ECR: Full access (create repositories, push images)
  - IAM: Read access (for role ARNs)
  - EC2: VPC and networking access
  - CloudWatch: Logs access
  - Elastic Load Balancing: Create and manage ALBs (optional)

## Project Overview

### Technology Stack

- **Framework**: Spring Boot 2.7.18
- **Java Version**: Java 8 (1.8)
- **Build Tool**: Maven
- **Package Type**: JAR (executable)
- **Application Type**: REST API / Microservice

### Application Configuration

- **Application Port**: 8080
- **Health Check Endpoint**: `/actuator/health`
- **Info Endpoint**: `/actuator/info`
- **Management Endpoints**: Spring Boot Actuator enabled

### Dependencies

- `spring-boot-starter-web`: Web application support
- `spring-boot-starter-actuator`: Health checks and monitoring
- `junit`: Unit testing framework

## Local Development Setup

### Building the Application Locally

```bash
# Clone the repository
cd /modernize-data/studio-data/TNT1001/APP3401/transformed-code/1092/studio-workspace/jvdb

# Build with Maven
mvn clean package

# Run locally
java -jar target/simple-maven-project-with-tests-1.0-SNAPSHOT.jar

# Test health endpoint
curl http://localhost:8080/actuator/health
```

### Running with Docker Compose

```bash
# Build and start the application
docker-compose up --build

# Run in detached mode
docker-compose up -d

# View logs
docker-compose logs -f

# Stop the application
docker-compose down
```

### Testing the Application

```bash
# Health check
curl http://localhost:8080/actuator/health

# Expected response:
# {"status":"UP"}

# Info endpoint
curl http://localhost:8080/actuator/info
```

## AWS ECS Fargate Prerequisites

### 1. AWS CLI Configuration

```bash
# Configure AWS credentials
aws configure

# Enter:
# - AWS Access Key ID
# - AWS Secret Access Key
# - Default region (e.g., us-east-1)
# - Default output format (json)

# Verify configuration
aws sts get-caller-identity
```

### 2. VPC and Networking Setup

ECS Fargate requires:

- **VPC**: Virtual Private Cloud
- **Subnets**: At least 2 subnets in different Availability Zones (for high availability)
- **Security Group**: Allowing inbound traffic on port 8080
- **Internet Gateway**: For public internet access (if using public subnets)

#### Create Security Group

```bash
# Create security group
aws ec2 create-security-group \
  --group-name jvdb-app-sg \
  --description "Security group for jvdb-app ECS service" \
  --vpc-id vpc-xxxxxxxxx

# Allow inbound traffic on port 8080
aws ec2 authorize-security-group-ingress \
  --group-id sg-xxxxxxxxx \
  --protocol tcp \
  --port 8080 \
  --cidr 0.0.0.0/0

# Allow all outbound traffic (default)
```

### 3. IAM Roles Setup

#### ECS Task Execution Role

Required for ECS to pull images from ECR and write logs to CloudWatch.

```bash
# Create trust policy file
cat > ecs-task-execution-trust-policy.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Service": "ecs-tasks.amazonaws.com"
      },
      "Action": "sts:AssumeRole"
    }
  ]
}
EOF

# Create role
aws iam create-role \
  --role-name ecsTaskExecutionRole \
  --assume-role-policy-document file://ecs-task-execution-trust-policy.json

# Attach managed policy
aws iam attach-role-policy \
  --role-name ecsTaskExecutionRole \
  --policy-arn arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy
```

#### ECS Task Role (Optional)

Required if your application needs to access other AWS services.

```bash
# Create task role
aws iam create-role \
  --role-name ecsTaskRole \
  --assume-role-policy-document file://ecs-task-execution-trust-policy.json

# Attach policies as needed (e.g., S3, DynamoDB, etc.)
```

### 4. CloudWatch Log Group

```bash
# Create log group
aws logs create-log-group --log-group-name /ecs/jvdb-app

# Set retention policy (optional, e.g., 7 days)
aws logs put-retention-policy \
  --log-group-name /ecs/jvdb-app \
  --retention-in-days 7
```

## Build and Push Docker Image

### Option 1: Using AWS ECR (Recommended)

```bash
# Navigate to project directory
cd /modernize-data/studio-data/TNT1001/APP3401/transformed-code/1092/studio-workspace/jvdb

# Run build and push script
chmod +x scripts/build-push.sh
./scripts/build-push.sh

# Follow prompts:
# 1. Select "1" for AWS ECR
# 2. Enter AWS Region (e.g., us-east-1)
# 3. Enter AWS Account ID (12-digit number)
# 4. Enter ECR repository name (e.g., jvdb-app)
# 5. Enter image tag (e.g., latest or v1.0.0)
```

### Option 2: Using Docker Hub

```bash
# Run build and push script
chmod +x scripts/build-push.sh
./scripts/build-push.sh

# Follow prompts:
# 1. Select "2" for Docker Hub
# 2. Enter Docker Hub username
# 3. Enter Docker Hub password or access token
# 4. Enter image tag (e.g., latest)
```

### Manual Build and Push (AWS ECR)

```bash
# Authenticate with ECR
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin \
  123456789012.dkr.ecr.us-east-1.amazonaws.com

# Create ECR repository (if not exists)
aws ecr create-repository \
  --repository-name jvdb-app \
  --region us-east-1

# Build image
docker build -t jvdb-app:latest .

# Tag image
docker tag jvdb-app:latest \
  123456789012.dkr.ecr.us-east-1.amazonaws.com/jvdb-app:latest

# Push image
docker push 123456789012.dkr.ecr.us-east-1.amazonaws.com/jvdb-app:latest
```

## ECS Fargate Deployment

### Understanding ECS Fargate

**AWS Fargate** is a serverless compute engine for containers that works with Amazon ECS. Key benefits:

- **No server management**: AWS manages the underlying infrastructure
- **Pay-per-use**: Only pay for the resources your containers use
- **Automatic scaling**: Scale containers up or down automatically
- **Security**: Built-in security isolation

### ECS Task Definition Explained

The task definition (`ecs/task-definition.json`) specifies:

- **Launch Type**: FARGATE (serverless)
- **Network Mode**: awsvpc (required for Fargate)
- **CPU and Memory**: Valid Fargate combinations:
  - CPU: "512" (.5 vCPU) → Memory: "1024" (1 GB)
  - CPU: "1024" (1 vCPU) → Memory: "2048" (2 GB)
  - CPU: "2048" (2 vCPU) → Memory: "4096" (4 GB)

- **Container Definitions**:
  - Image URI from ECR or Docker Hub
  - Port mappings (8080)
  - Environment variables (JAVA_OPTS, SPRING_PROFILES_ACTIVE)
  - Health check configuration
  - CloudWatch logging

- **IAM Roles**:
  - Execution Role: For ECS to pull images and write logs
  - Task Role: For application to access AWS services

### ECS Service Configuration

The service definition (`ecs/service-definition.json`) specifies:

- **Desired Count**: Number of tasks to run (default: 2)
- **Launch Type**: FARGATE
- **Network Configuration**:
  - Subnets (at least 2 for HA)
  - Security groups
  - Public IP assignment

- **Deployment Configuration**:
  - Maximum percent: 200% (allows rolling updates)
  - Minimum healthy percent: 50%
  - Circuit breaker: Automatic rollback on failure

- **Load Balancer** (optional):
  - Target group ARN
  - Container name and port
  - Health check grace period: 300 seconds

### Deployment Steps

#### Step 1: Deploy to ECS Fargate

```bash
# Navigate to project directory
cd /modernize-data/studio-data/TNT1001/APP3401/transformed-code/1092/studio-workspace/jvdb

# Run deployment script
chmod +x scripts/deploy-image.sh
./scripts/deploy-image.sh
```

#### Step 2: Follow Prompts

The script will prompt for:

1. **AWS Region**: e.g., us-east-1
2. **ECS Cluster Name**: e.g., jvdb-cluster (will be created if not exists)
3. **VPC ID**: e.g., vpc-xxxxxxxxx
4. **Subnet IDs**: Comma-separated, e.g., subnet-xxxxx,subnet-yyyyy
5. **Security Group ID**: e.g., sg-xxxxxxxxx
6. **ECR Image URI**: e.g., 123456789012.dkr.ecr.us-east-1.amazonaws.com/jvdb-app:latest
7. **Load Balancer**: y/n (optional)

#### Step 3: Wait for Deployment

The script will:

1. Verify/create ECS cluster
2. Register task definition
3. Create or update ECS service
4. Wait for service stability (2-5 minutes)
5. Display deployment status

### Deployment Output

Successful deployment will show:

```
=====================================
✓ Deployment Completed Successfully
=====================================

Cluster: jvdb-cluster
Service: jvdb-app-service
Task Definition: arn:aws:ecs:us-east-1:123456789012:task-definition/jvdb-app-task:1
CloudWatch Logs: /ecs/jvdb-app
```

## Verification and Testing

### Check Service Status

```bash
# Describe service
aws ecs describe-services \
  --cluster jvdb-cluster \
  --services jvdb-app-service \
  --region us-east-1

# List running tasks
aws ecs list-tasks \
  --cluster jvdb-cluster \
  --service-name jvdb-app-service \
  --region us-east-1

# Describe task details
aws ecs describe-tasks \
  --cluster jvdb-cluster \
  --tasks <task-arn> \
  --region us-east-1
```

### View Logs

```bash
# View CloudWatch logs
aws logs tail /ecs/jvdb-app --follow

# View logs for specific task
aws logs get-log-events \
  --log-group-name /ecs/jvdb-app \
  --log-stream-name ecs/jvdb-app/<task-id>
```

### Test Application

If using Application Load Balancer:

```bash
# Get ALB DNS name
aws elbv2 describe-load-balancers \
  --names jvdb-app-alb \
  --query 'LoadBalancers[0].DNSName' \
  --output text

# Test health endpoint
curl http://<alb-dns-name>/actuator/health

# Expected response:
# {"status":"UP"}
```

If using public IP (without ALB):

```bash
# Get task public IP
aws ecs describe-tasks \
  --cluster jvdb-cluster \
  --tasks <task-arn> \
  --query 'tasks[0].attachments[0].details[?name==`networkInterfaceId`].value' \
  --output text | xargs -I {} aws ec2 describe-network-interfaces \
  --network-interface-ids {} \
  --query 'NetworkInterfaces[0].Association.PublicIp' \
  --output text

# Test health endpoint
curl http://<public-ip>:8080/actuator/health
```

## Troubleshooting

### Common Issues

#### 1. Task Fails to Start

**Symptoms**: Tasks stuck in PENDING or immediately transition to STOPPED

**Possible Causes**:
- Invalid CPU/memory combination
- Image pull failure (check ECR permissions)
- Container startup failure

**Solutions**:
```bash
# Check stopped tasks
aws ecs describe-tasks \
  --cluster jvdb-cluster \
  --tasks <task-arn> \
  --include TAGS

# Check stopped reason
aws ecs describe-tasks \
  --cluster jvdb-cluster \
  --tasks <task-arn> \
  --query 'tasks[0].stoppedReason'

# Check CloudWatch logs for startup errors
aws logs tail /ecs/jvdb-app --follow
```

#### 2. Health Check Failures

**Symptoms**: Tasks repeatedly fail health checks and restart

**Solutions**:
- Increase `startPeriod` in task definition (default: 60s)
- Verify health endpoint is accessible: `/actuator/health`
- Check application logs for startup errors
- Ensure Spring Boot Actuator is enabled

#### 3. Network Connectivity Issues

**Symptoms**: Cannot access application from internet

**Solutions**:
- Verify security group allows inbound traffic on port 8080
- Ensure subnets have route to internet gateway
- Check Network ACLs
- Verify `assignPublicIp: ENABLED` in service definition

#### 4. Image Pull Errors

**Symptoms**: CannotPullContainerError

**Solutions**:
```bash
# Verify ECR repository exists
aws ecr describe-repositories --repository-names jvdb-app

# Check execution role has ECR permissions
aws iam get-role-policy \
  --role-name ecsTaskExecutionRole \
  --policy-name AmazonECSTaskExecutionRolePolicy

# Verify image exists in ECR
aws ecr list-images --repository-name jvdb-app
```

#### 5. Insufficient Memory or CPU

**Symptoms**: Tasks OOMKilled or CPU throttling

**Solutions**:
- Increase task CPU and memory in task definition
- Monitor CloudWatch metrics for resource usage
- Optimize JVM heap settings (JAVA_OPTS)

### Debugging Commands

```bash
# Enable ECS Exec for debugging (interactive shell)
aws ecs update-service \
  --cluster jvdb-cluster \
  --service jvdb-app-service \
  --enable-execute-command

# Execute command in running task
aws ecs execute-command \
  --cluster jvdb-cluster \
  --task <task-arn> \
  --container jvdb-app \
  --interactive \
  --command "/bin/sh"
```

## Scaling and Management

### Manual Scaling

```bash
# Scale service to 4 tasks
aws ecs update-service \
  --cluster jvdb-cluster \
  --service jvdb-app-service \
  --desired-count 4

# Scale down to 1 task
aws ecs update-service \
  --cluster jvdb-cluster \
  --service jvdb-app-service \
  --desired-count 1
```

### Auto Scaling

```bash
# Register scalable target
aws application-autoscaling register-scalable-target \
  --service-namespace ecs \
  --scalable-dimension ecs:service:DesiredCount \
  --resource-id service/jvdb-cluster/jvdb-app-service \
  --min-capacity 2 \
  --max-capacity 10

# Create scaling policy (target tracking - CPU)
aws application-autoscaling put-scaling-policy \
  --policy-name jvdb-app-cpu-scaling \
  --service-namespace ecs \
  --scalable-dimension ecs:service:DesiredCount \
  --resource-id service/jvdb-cluster/jvdb-app-service \
  --policy-type TargetTrackingScaling \
  --target-tracking-scaling-policy-configuration file://scaling-policy.json
```

scaling-policy.json:
```json
{
  "TargetValue": 75.0,
  "PredefinedMetricSpecification": {
    "PredefinedMetricType": "ECSServiceAverageCPUUtilization"
  },
  "ScaleOutCooldown": 60,
  "ScaleInCooldown": 60
}
```

### Blue/Green Deployments

For zero-downtime deployments:

```bash
# Update service with new task definition
aws ecs update-service \
  --cluster jvdb-cluster \
  --service jvdb-app-service \
  --task-definition jvdb-app-task:2 \
  --force-new-deployment

# ECS will:
# 1. Start new tasks with new task definition
# 2. Wait for health checks to pass
# 3. Drain connections from old tasks
# 4. Stop old tasks
```

### Rolling Updates

Configured in service definition:
- `maximumPercent: 200` - Can run 2x desired count during update
- `minimumHealthyPercent: 50` - Must maintain at least 50% capacity

Example: If desired count = 2
- Start 2 new tasks (total: 4 tasks = 200%)
- Wait for new tasks to be healthy
- Stop 2 old tasks (remaining: 2 tasks = 100%)

## Security Best Practices

### 1. Use Least Privilege IAM Roles

- Grant only necessary permissions to task execution and task roles
- Use separate roles for different services
- Regularly audit IAM policies

### 2. Container Security

- Run as non-root user (configured in Dockerfile)
- Use minimal base images (alpine, distroless)
- Regularly update dependencies and base images
- Scan images for vulnerabilities

```bash
# Scan ECR image for vulnerabilities
aws ecr start-image-scan \
  --repository-name jvdb-app \
  --image-id imageTag=latest

# Get scan results
aws ecr describe-image-scan-findings \
  --repository-name jvdb-app \
  --image-id imageTag=latest
```

### 3. Network Security

- Use private subnets with NAT gateway for production
- Restrict security group ingress to known sources
- Use VPC endpoints for AWS services (ECR, CloudWatch)
- Enable VPC Flow Logs

### 4. Secrets Management

Use AWS Secrets Manager or Systems Manager Parameter Store:

```json
{
  "secrets": [
    {
      "name": "DB_PASSWORD",
      "valueFrom": "arn:aws:secretsmanager:us-east-1:123456789012:secret:jvdb-app/db-password"
    }
  ]
}
```

### 5. Logging and Monitoring

- Enable CloudWatch Container Insights
- Set up CloudWatch alarms for critical metrics
- Use AWS X-Ray for distributed tracing
- Implement centralized log aggregation

### 6. Compliance

- Enable AWS Config for compliance monitoring
- Use AWS Security Hub for security findings
- Implement AWS CloudTrail for audit logging

## Spring Boot Specific Configurations

### JVM Tuning for Containers

Configured in task definition environment variables:

```bash
JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -XX:+UnlockExperimentalVMOptions -Djava.security.egd=file:/dev/./urandom"
```

**Explanation**:
- `-Xmx512m`: Maximum heap size (512 MB)
- `-Xms256m`: Initial heap size (256 MB)
- `-XX:+UseContainerSupport`: Enable container-aware JVM
- `-XX:MaxRAMPercentage=75.0`: Use 75% of container memory for heap
- `-Djava.security.egd=file:/dev/./urandom`: Faster startup (non-blocking entropy)

### Spring Profiles

Use Spring profiles for environment-specific configuration:

```bash
SPRING_PROFILES_ACTIVE=docker,production
```

Create `application-docker.yml`:
```yaml
server:
  port: 8080
  shutdown: graceful

spring:
  lifecycle:
    timeout-per-shutdown-phase: 30s

management:
  endpoints:
    web:
      exposure:
        include: health,info,metrics
  endpoint:
    health:
      show-details: always
```

### Graceful Shutdown

Configured in Dockerfile with dumb-init:

```dockerfile
ENTRYPOINT ["dumb-init", "--"]
CMD ["sh", "-c", "java $JAVA_OPTS -jar app.jar"]
```

Benefits:
- Proper signal handling (SIGTERM)
- Allows Spring Boot to complete in-flight requests
- Prevents zombie processes

## Cost Optimization

### Fargate Pricing

Fargate pricing is based on vCPU and memory:

- **vCPU**: $0.04048 per vCPU per hour
- **Memory**: $0.004445 per GB per hour

Example: Task with 0.5 vCPU and 1 GB memory:
- Hourly cost: (0.5 × $0.04048) + (1 × $0.004445) = $0.024685
- Daily cost: $0.024685 × 24 = $0.592
- Monthly cost: $0.592 × 30 = $17.76

### Cost Optimization Tips

1. **Right-size resources**: Use smallest CPU/memory that meets requirements
2. **Use Spot capacity**: Fargate Spot for fault-tolerant workloads (70% discount)
3. **Auto-scale appropriately**: Scale down during low-traffic periods
4. **Use Savings Plans**: Commit to consistent usage for discounts
5. **Optimize container startup**: Faster startup = lower costs

### Monitoring Costs

```bash
# View Fargate usage
aws ce get-cost-and-usage \
  --time-period Start=2024-01-01,End=2024-01-31 \
  --granularity MONTHLY \
  --metrics UnblendedCost \
  --filter file://filter.json
```

filter.json:
```json
{
  "Dimensions": {
    "Key": "SERVICE",
    "Values": ["Amazon Elastic Container Service"]
  }
}
```

## Additional Resources

- [AWS ECS Fargate Documentation](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/AWS_Fargate.html)
- [Spring Boot in Containers](https://spring.io/guides/topicals/spring-boot-docker)
- [AWS ECS Best Practices](https://docs.aws.amazon.com/AmazonECS/latest/bestpracticesguide/intro.html)
- [Container Security Best Practices](https://aws.amazon.com/blogs/containers/security-best-practices-for-amazon-ecs/)

## Support and Maintenance

For issues or questions:

1. Check CloudWatch logs: `/ecs/jvdb-app`
2. Review ECS service events
3. Check AWS Health Dashboard
4. Review Spring Boot Actuator endpoints
5. Contact AWS Support (if applicable)

---

**Last Updated**: 2024-01-30
**Version**: 1.0.0
**Maintained By**: DevOps Team