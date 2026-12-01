bucket         = "REPLACE_WITH_BOOTSTRAP_BUCKET"
key            = "eks-gitops/prod/terraform.tfstate"
region         = "us-east-1"
dynamodb_table = "REPLACE_WITH_BOOTSTRAP_LOCK_TABLE"
encrypt        = true
