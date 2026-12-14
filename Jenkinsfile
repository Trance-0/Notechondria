pipeline {
  agent {
    node {
      label 'local-docker'
      // Same absolute path on the agent and Docker host for read-only mounts.
      customWorkspace '/home/motuariki/Documents/DockerVolumes/jenkins/notechondria-candidate'
    }
  }
  options {
    timestamps()
    disableConcurrentBuilds()
    skipDefaultCheckout(true)
    timeout(time: 120, unit: 'MINUTES')
    buildDiscarder(logRotator(numToKeepStr: '20', artifactNumToKeepStr: '4'))
  }
  environment {
    BUILDX_BUILDER = 'notechondria-local'
    NO_PROXY = 'localhost,127.0.0.1,::1'
    no_proxy = 'localhost,127.0.0.1,::1'
  }
  triggers { githubPush() }
  stages {
    stage('Checkout candidate') {
      steps {
        deleteDir()
        script { env.GIT_COMMIT = checkout(scm).GIT_COMMIT }
        sh 'bash deployment/jenkins/scripts/prepare_builder.sh'
      }
    }
    stage('Verify and package') {
      options { timeout(time: 5, unit: 'MINUTES', activity: true) }
      stages {
        stage('Django and MCP') {
          steps { sh 'bash deployment/jenkins/scripts/test_backend.sh' }
        }
        stage('Flutter and browser storage') {
          steps { sh 'bash deployment/jenkins/scripts/test_frontends.sh' }
        }
        stage('Web, docs and Chromium') {
          steps { sh 'bash deployment/jenkins/scripts/package_pages.sh' }
        }
      }
    }
  }
  post {
    always { archiveArtifacts artifacts: 'verification/**', allowEmptyArchive: true }
    success {
      archiveArtifacts artifacts: 'artifacts/*', fingerprint: true
      echo 'Candidate archived. Publishing and production require a verified stable GitHub release.'
    }
  }
}
