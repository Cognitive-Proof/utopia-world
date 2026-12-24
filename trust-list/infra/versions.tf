terraform {
  required_version = ">= 1.9"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.7"
    }
  }

  # Local state (gitignored). Move it to a GCS backend if anyone else needs to run this.
}

provider "google" {
  project = var.project_id

  billing_project       = var.project_id
  user_project_override = true
}
