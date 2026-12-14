// Isolated preflight for an unpublished Git commit. No SCM hooks or deployment.
pipeline {
  agent {
    node {
      label 'built-in'
      customWorkspace '/home/motuariki/Documents/DockerVolumes/jenkins/notechondria-verify/workspace'
    }
  }
  environment { BUILDX_BUILDER = 'notechondria-local' }
  options {
    skipDefaultCheckout(true)
    disableConcurrentBuilds()
    timeout(time: 120, unit: 'MINUTES')
    buildDiscarder(logRotator(numToKeepStr: '12', artifactNumToKeepStr: '3'))
  }
  stages {
    stage('Exact snapshot') {
      steps {
        deleteDir()
        sh '''set -eu
cp ../source.tar.gz ../SHA256SUMS .
sha256sum -c SHA256SUMS
gzip -dc source.tar.gz | git get-tar-commit-id > revision
grep -Ex '[a-f0-9]{40}' revision
tar xzf source.tar.gz
bash deployment/jenkins/scripts/prepare_builder.sh
'''
        script { env.GIT_COMMIT = readFile('revision').trim() }
      }
    }
    stage('Verify and package') {
      options { timeout(time: 5, unit: 'MINUTES', activity: true) }
      steps {
        sh 'bash deployment/jenkins/scripts/test_backend.sh'
        sh 'bash deployment/jenkins/scripts/test_frontends.sh'
        sh 'bash deployment/jenkins/scripts/package_pages.sh'
      }
    }
  }
  post {
    always { archiveArtifacts artifacts: 'verification/**', allowEmptyArchive: true }
    success { archiveArtifacts artifacts: 'artifacts/*,revision', fingerprint: true }
  }
}
