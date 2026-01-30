#!/bin/bash
set -e
set -o pipefail

echo "====================================="
echo "AWS ECS Fargate Deployment Script"
echo "====================================="
echo ""

# Project configuration
PROJECT_NAME="jvdb-app"
TASK_FAMILY="${PROJECT_NAME}-task"
SERVICE_NAME="${PROJECT_NAME}-service"

echo "Project: $PROJECT_NAME"
echo "Task Family: $TASK_FAMILY"
echo "Service Name: $SERVICE_NAME"
echo ""

# AWS Configuration
echo "=== AWS Configuration ==="
read -p "Enter AWS Region (e.g., us-east-1): " AWS_REGION
read -p "Enter ECS Cluster Name: " CLUSTER_NAME

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ]; then
    echo "ERROR: AWS Region and Cluster Name are required"
    exit 1
fi

echo ""
echo "Getting AWS Account ID..."
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

if [ -z "$ACCOUNT_ID" ]; then
    echo "ERROR: Failed to retrieve AWS Account ID"
    exit 1
fi

echo "AWS Account ID: $ACCOUNT_ID"
echo ""

# Network Configuration
echo "=== Network Configuration ==="
read -p "Enter VPC ID: " VPC_ID
read -p "Enter Subnet IDs (comma-separated, at least 2): " SUBNETS_INPUT
read -p "Enter Security Group ID: " SECURITY_GROUP

if [ -z "$VPC_ID" ] || [ -z "$SUBNETS_INPUT" ] || [ -z "$SECURITY_GROUP" ]; then
    echo "ERROR: VPC ID, Subnet IDs, and Security Group ID are required"
    exit 1
fi

# Convert comma-separated subnets to array
IFS=',' read -ra SUBNETS_ARRAY <<< "$SUBNETS_INPUT"
SUBNET_1="${SUBNETS_ARRAY[0]}"
SUBNET_2="${SUBNETS_ARRAY[1]:-$SUBNET_1}"

# Trim whitespace
SUBNET_1=$(echo "$SUBNET_1" | xargs)
SUBNET_2=$(echo "$SUBNET_2" | xargs)

echo "VPC: $VPC_ID"
echo "Subnets: $SUBNET_1, $SUBNET_2"
echo "Security Group: $SECURITY_GROUP"
echo ""

# Image Configuration
echo "=== Container Image Configuration ==="
read -p "Enter ECR Image URI (e.g., 123456789.dkr.ecr.us-east-1.amazonaws.com/jvdb-app:latest): " IMAGE_URI

if [ -z "$IMAGE_URI" ]; then
    echo "ERROR: Image URI is required"
    exit 1
fi

echo "Image URI: $IMAGE_URI"
echo ""

# Load Balancer Configuration
echo "=== Load Balancer Configuration ==="
read -p "Do you need an Application Load Balancer for this service? (y/n): " NEEDS_LB

TARGET_GROUP_ARN=""
if [[ "$NEEDS_LB" =~ ^[Yy]$ ]]; then
    echo ""
    echo "Creating Application Load Balancer and Target Group..."
    
    # Create Target Group with target-type ip (required for Fargate awsvpc)
    TARGET_GROUP_NAME="${PROJECT_NAME}-tg"
    TARGET_GROUP_ARN=$(aws elbv2 create-target-group \
        --name "$TARGET_GROUP_NAME" \
        --protocol HTTP \
        --port 8080 \
        --vpc-id "$VPC_ID" \
        --target-type ip \
        --health-check-enabled \
        --health-check-protocol HTTP \
        --health-check-path "/actuator/health" \
        --health-check-interval-seconds 30 \
        --health-check-timeout-seconds 5 \
        --healthy-threshold-count 2 \
        --unhealthy-threshold-count 3 \
        --region "$AWS_REGION" \
        --query 'TargetGroups[0].TargetGroupArn' \
        --output text 2>/dev/null || echo "")
    
    if [ -z "$TARGET_GROUP_ARN" ]; then
        # Target group might already exist
        TARGET_GROUP_ARN=$(aws elbv2 describe-target-groups \
            --names "$TARGET_GROUP_NAME" \
            --region "$AWS_REGION" \
            --query 'TargetGroups[0].TargetGroupArn' \
            --output text 2>/dev/null || echo "")
    fi
    
    if [ -z "$TARGET_GROUP_ARN" ]; then
        echo "WARNING: Failed to create or find target group. Proceeding without load balancer."
        NEEDS_LB="n"
    else
        echo "Target Group ARN: $TARGET_GROUP_ARN"
        echo "NOTE: You need to create an ALB and attach this target group manually or use an existing ALB."
    fi
fi

echo ""

# Check if cluster exists
echo "=== Checking ECS Cluster ==="
aws ecs describe-clusters --clusters "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null 2>&1 || {
    echo "Cluster does not exist. Creating ECS cluster: $CLUSTER_NAME"
    aws ecs create-cluster --cluster-name "$CLUSTER_NAME" --region "$AWS_REGION"
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to create ECS cluster"
        exit 1
    fi
    echo "ECS cluster created successfully"
}
echo "✓ Cluster verified: $CLUSTER_NAME"
echo ""

# Prepare task definition
echo "=== Preparing Task Definition ==="
cp ecs/task-definition.json ecs/task-definition-deployed.json

sed -i "s|{{IMAGE_URI}}|$IMAGE_URI|g" ecs/task-definition-deployed.json
sed -i "s|{{AWS_REGION}}|$AWS_REGION|g" ecs/task-definition-deployed.json
sed -i "s|{{ACCOUNT_ID}}|$ACCOUNT_ID|g" ecs/task-definition-deployed.json

echo "✓ Task definition prepared"
echo ""

# Register task definition
echo "=== Registering Task Definition ==="
TASK_DEF_ARN=$(aws ecs register-task-definition \
    --cli-input-json file://ecs/task-definition-deployed.json \
    --region "$AWS_REGION" \
    --query 'taskDefinition.taskDefinitionArn' \
    --output text)

if [ -z "$TASK_DEF_ARN" ]; then
    echo "ERROR: Failed to register task definition"
    exit 1
fi

echo "✓ Task definition registered: $TASK_DEF_ARN"
echo ""

# Prepare service definition
echo "=== Preparing Service Definition ==="
cp ecs/service-definition.json ecs/service-definition-deployed.json

sed -i "s|{{CLUSTER_NAME}}|$CLUSTER_NAME|g" ecs/service-definition-deployed.json
sed -i "s|{{SUBNET_1}}|$SUBNET_1|g" ecs/service-definition-deployed.json
sed -i "s|{{SUBNET_2}}|$SUBNET_2|g" ecs/service-definition-deployed.json
sed -i "s|{{SECURITY_GROUP}}|$SECURITY_GROUP|g" ecs/service-definition-deployed.json

if [[ "$NEEDS_LB" =~ ^[Yy]$ ]] && [ -n "$TARGET_GROUP_ARN" ]; then
    sed -i "s|{{TARGET_GROUP_ARN}}|$TARGET_GROUP_ARN|g" ecs/service-definition-deployed.json
else
    # Remove loadBalancers section if no LB needed
    sed -i '/"loadBalancers":/,/],/d' ecs/service-definition-deployed.json
    sed -i '/"healthCheckGracePeriodSeconds":/d' ecs/service-definition-deployed.json
fi

echo "✓ Service definition prepared"
echo ""

# Check if service exists
echo "=== Checking ECS Service ==="
EXISTING_SERVICE=$(aws ecs describe-services \
    --cluster "$CLUSTER_NAME" \
    --services "$SERVICE_NAME" \
    --region "$AWS_REGION" \
    --query 'services[0].serviceName' \
    --output text 2>/dev/null || echo "None")

if [ "$EXISTING_SERVICE" = "None" ] || [ -z "$EXISTING_SERVICE" ]; then
    echo "Service does not exist. Creating new service: $SERVICE_NAME"
    aws ecs create-service \
        --cli-input-json file://ecs/service-definition-deployed.json \
        --region "$AWS_REGION"
    
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to create ECS service"
        exit 1
    fi
    echo "✓ Service created successfully"
else
    echo "Service exists. Updating service: $SERVICE_NAME"
    aws ecs update-service \
        --cluster "$CLUSTER_NAME" \
        --service "$SERVICE_NAME" \
        --task-definition "$TASK_DEF_ARN" \
        --force-new-deployment \
        --region "$AWS_REGION"
    
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to update ECS service"
        exit 1
    fi
    echo "✓ Service updated successfully"
fi

echo ""

# Wait for service stability
echo "=== Waiting for Service Stability ==="
echo "This may take several minutes..."
aws ecs wait services-stable \
    --cluster "$CLUSTER_NAME" \
    --services "$SERVICE_NAME" \
    --region "$AWS_REGION"

if [ $? -ne 0 ]; then
    echo "WARNING: Service stability check timed out or failed"
    echo "Check the ECS console for service status"
else
    echo "✓ Service is stable"
fi

echo ""

# Verify deployment
echo "=== Deployment Verification ==="
aws ecs describe-services \
    --cluster "$CLUSTER_NAME" \
    --services "$SERVICE_NAME" \
    --region "$AWS_REGION" \
    --query 'services[0].{Status:status,Running:runningCount,Desired:desiredCount}' \
    --output table

echo ""
echo "====================================="
echo "✓ Deployment Completed Successfully"
echo "====================================="
echo ""
echo "Cluster: $CLUSTER_NAME"
echo "Service: $SERVICE_NAME"
echo "Task Definition: $TASK_DEF_ARN"
if [[ "$NEEDS_LB" =~ ^[Yy]$ ]] && [ -n "$TARGET_GROUP_ARN" ]; then
    echo "Target Group: $TARGET_GROUP_ARN"
    echo ""
    echo "NOTE: To access the application, attach an Application Load Balancer to the target group."
fi
echo ""
echo "CloudWatch Logs: /ecs/$PROJECT_NAME"
echo ""
echo "To view service status:"
echo "aws ecs describe-services --cluster $CLUSTER_NAME --services $SERVICE_NAME --region $AWS_REGION"
echo ""
echo "To view running tasks:"
echo "aws ecs list-tasks --cluster $CLUSTER_NAME --service-name $SERVICE_NAME --region $AWS_REGION"
echo ""

# Cleanup temporary files
rm -f ecs/task-definition-deployed.json
rm -f ecs/service-definition-deployed.json