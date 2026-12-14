// Manual job on spark-e004. No main webhook, cron, or credentials in parameters.
pipeline {
  agent {
    node {
      label 'built-in'
      customWorkspace '/home/motuariki/Documents/DockerVolumes/jenkins/notechondria-release'
    }
  }
  parameters {
    string(name: 'RELEASE_TAG', description: 'Approved stable GitHub release, e.g. v0.1.204')
    string(name: 'RELEASE_COMMIT', description: 'Full SHA verified on Jenkins')
  }
  options {
    skipDefaultCheckout(true)
    disableConcurrentBuilds()
    timeout(time: 90, unit: 'MINUTES')
    buildDiscarder(logRotator(numToKeepStr: '12'))
  }
  environment {
    BUILDX_BUILDER = 'notechondria-local'
    COMPOSE_PARALLEL_LIMIT = '1'
    BACKEND_BUILD_TARGET = 'stable'
    GIT_COMMIT = "${params.RELEASE_COMMIT}"
    ENV_FILE_PATH = "${WORKSPACE}/.env.deploy"
    DATA_DIR = '/home/motuariki/Documents/DockerVolumes/notechondria'
    NO_PROXY = 'localhost,127.0.0.1,::1'
    no_proxy = 'localhost,127.0.0.1,::1'
  }
  stages {
    stage('Published tag') {
      steps {
        deleteDir()
        sh '''#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$RELEASE_TAG" =~ ^v[0-9]+\\.[0-9]+\\.[0-9]+$ && "$GIT_COMMIT" =~ ^[a-f0-9]{40}$ ]]
git init -q
timeout 2m git fetch -q --depth=1 https://github.com/Trance-0/Notechondria.git "refs/tags/$RELEASE_TAG"
git checkout --detach FETCH_HEAD
test "$(git rev-parse HEAD)" = "$GIT_COMMIT"
test "v$(cat VERSION)" = "$RELEASE_TAG"
python3 deployment/jenkins/scripts/verify_release.py "$RELEASE_TAG" "$GIT_COMMIT"
bash deployment/jenkins/scripts/prepare_builder.sh
'''
      }
    }
    stage('Promote') {
      options { timeout(time: 5, unit: 'MINUTES', activity: true) }
      stages {
        stage('Preserve production data') {
          steps {
            sh '''set -eu
scripts=deployment/jenkins/scripts
bash "$scripts/prepare_storage.sh"
bash "$scripts/prepare_env.sh" "$ENV_FILE_PATH" "$DATA_DIR/secrets/deploy.env"
timeout 5m bash "$scripts/backup_postgres.sh" "$ENV_FILE_PATH" "$DATA_DIR/backups" "$WORKSPACE"
'''
          }
        }
        stage('Backend') {
          steps { sh 'bash deployment/jenkins/scripts/deploy_backend.sh "$WORKSPACE" "$ENV_FILE_PATH"' }
        }
        stage('Apps and gateway') {
          steps {
            sh 'bash deployment/jenkins/scripts/deploy_frontends.sh "$ENV_FILE_PATH"'
            sh 'bash deployment/jenkins/scripts/deploy_gateway.sh "$ENV_FILE_PATH"'
          }
        }
        stage('Production health and browser') {
          steps { sh 'bash deployment/jenkins/scripts/verify_deployment.sh "$ENV_FILE_PATH"' }
        }
      }
    }
  }
  post {
    always {
      sh 'rm -f "$WORKSPACE/.env.deploy"'
      archiveArtifacts artifacts: 'verification/**', allowEmptyArchive: true
    }
  }
}
