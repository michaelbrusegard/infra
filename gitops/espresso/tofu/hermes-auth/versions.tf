terraform {
  required_version = "~> 1.11.5"

  required_providers {
    pocketid = {
      source  = "pocket-id/pocketid"
      version = "3.2.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.9.1"
    }
  }
}
