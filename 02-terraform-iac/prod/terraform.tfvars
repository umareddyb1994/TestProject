# Terraform Variables - Production Environment Configuration

aws_region                = "us-east-1"
environment               = "prod"
project_name              = "banking-platform"
team_name                 = "DevOps"
cost_center               = "ENGINEERING"
vpc_cidr                  = "10.0.0.0/16"
eks_cluster_version       = "1.29"
eks_node_instance_types   = ["m5.2xlarge", "m5.4xlarge"]
eks_min_nodes             = 3
eks_max_nodes             = 20
eks_desired_nodes         = 5
rds_instance_class        = "db.r5.2xlarge"
rds_allocated_storage     = 500
rds_backup_retention_days = 35
enable_nat_gateway        = true
enable_vpn_gateway        = false
domain_name               = "banking.example.com"
enable_monitoring         = true
enable_logging            = true
