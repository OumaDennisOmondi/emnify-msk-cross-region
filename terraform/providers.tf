terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.60"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.5"
    }
  }
}

# Primary Region (active)
provider "aws" {
  region = var.primary_region
}

# Secondary Region (standby) - referenced as aws.secondary
provider "aws" {
  alias  = "secondary"
  region = var.secondary_region
}
