locals {
  name = "${var.project_name}-${var.environment}"
  azs  = slice(data.aws_availability_zones.available.names, 0, 3)

  tags = merge(
    {
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "terraform"
      Owner       = "platform-team"
      CostCenter  = "engineering"
    },
    var.tags,
  )
}

module "vpc" {
  source = "./modules/vpc"

  name                       = local.name
  cidr_block                 = var.vpc_cidr
  azs                        = local.azs
  single_nat_gateway         = var.single_nat_gateway
  enable_flow_logs           = var.enable_flow_logs
  enable_interface_endpoints = var.enable_interface_endpoints
  tags                       = local.tags
}

module "eks" {
  source = "./modules/eks"

  cluster_name                 = local.name
  cluster_version              = var.cluster_version
  vpc_id                       = module.vpc.vpc_id
  subnet_ids                   = module.vpc.private_subnet_ids
  node_instance_types          = var.node_instance_types
  node_min_size                = var.node_min_size
  node_desired_size            = var.node_desired_size
  node_max_size                = var.node_max_size
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs
  cluster_admin_arns           = var.cluster_admin_arns
  tags                         = local.tags
}
