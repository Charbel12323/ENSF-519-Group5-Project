// Boardly CI/CD (Multibranch Pipeline).
//
// Every build:  Install -> Lint & typecheck -> Unit tests -> Build images -> Selenium E2E
// main only:    Publish images -> Provision server -> Configure server -> Run containers -> Kubernetes orchestration
//
// Each stage after Install is reported to GitHub as "Jenkins / <stage>". The deploy stages only run
// if everything before them passed. See README.md and deploy/README.md for the Jenkins setup.

import groovy.transform.Field

// Stage name -> what it does (printed when the stage starts).
@Field final Map CHECKS = [
  'Lint & typecheck'        : 'run ESLint and tsc on the backend and the frontend',
  'Unit tests'              : 'run Vitest on the backend and the frontend',
  'Build images'            : 'build the backend, frontend and Selenium Docker images',
  'Selenium E2E'            : 'start the app from those images and run the Selenium suite against it',
  'Publish images'          : 'push the images Selenium just tested to Docker Hub',
  'Provision server'        : 'create the Kubernetes server on AWS with Terraform, or put it back as described',
  'Configure server'        : 'install Kubernetes (k3s) on the server with Ansible',
  'Run containers'          : 'deploy the new images to Kubernetes with Ansible and smoke-test the app',
  'Kubernetes orchestration': 'show scaling, self-healing and the rollout history',
]
@Field final List DEPLOY_STAGES = [
  'Publish images', 'Provision server', 'Configure server', 'Run containers', 'Kubernetes orchestration',
]

@Field final String NODE_IMAGE = 'node:22-alpine'

@Field final String SSH_TO_ANSIBLE =
  'ssh -i "$SSH_KEY" -o BatchMode=yes -o StrictHostKeyChecking=accept-new "$SSH_USER@$ANSIBLE_HOST"'

// A new push to a PR cancels its running build; main builds queue so a deploy is never cut off.
properties([
  disableConcurrentBuilds(abortPrevious: env.BRANCH_NAME != 'main'),
  buildDiscarder(logRotator(numToKeepStr: '30')),
])

// Last status posted per check, used by the summary and the final cleanup.
@Field Map results = [:]

List checksForThisBuild() {
  List names = CHECKS.keySet().toList()
  if (env.BRANCH_NAME != 'main') {
    names.removeAll(DEPLOY_STAGES)
  }
  return names
}

void report(String name, String status, String description) {
  results[name] = [status: status, description: description]
  try {
    githubNotify context: "Jenkins / ${name}", status: status, description: description
  } catch (InterruptedException e) {
    throw e
  } catch (NoSuchMethodError e) {
    echo "WARNING: install the 'Pipeline: GitHub Notify Step' plugin to see each check on GitHub."
  } catch (Exception e) {
    echo "WARNING: could not post 'Jenkins / ${name}' to GitHub: ${e.message}"
  }
}

String elapsedSince(long startMs) {
  long s = (currentBuild.duration - startMs).intdiv(1000)
  return s >= 60 ? "${s.intdiv(60)}m ${s % 60}s" : "${s}s"
}

// Runs body as the GitHub check for the current stage.
void check(Closure body) {
  String name = env.STAGE_NAME
  echo "${name}: ${CHECKS[name]}"
  long start = currentBuild.duration
  report(name, 'PENDING', 'Running')
  try {
    body()
  } catch (e) {
    report(name, 'FAILURE', "Failed after ${elapsedSince(start)}")
    throw e
  }
  report(name, 'SUCCESS', "Passed in ${elapsedSince(start)}")
}

// Runs `npm <args>` for one app in a throwaway Node container. The #! line stops Jenkins from
// echoing the docker command, so the log only shows the npm command and its output.
void npmIn(String app, String args) {
  sh label: "${app}: npm ${args}", script: """#!/bin/sh -e
echo "\$ cd ${app} && npm ${args}"
exec docker run --rm --init -u "\$(id -u):\$(id -g)" -e HOME=/tmp -e CI=true -e NO_COLOR=1 \\
  -e PRISMA_HIDE_UPDATE_MESSAGE=1 -v "\$WORKSPACE:\$WORKSPACE" -w "\$WORKSPACE/${app}" ${NODE_IMAGE} npm ${args}
"""
}

void withAnsibleSsh(Closure body) {
  withCredentials([sshUserPrivateKey(credentialsId: 'ansible-ssh-key',
                                     keyFileVariable: 'SSH_KEY',
                                     usernameVariable: 'SSH_USER')]) {
    body()
  }
}

// Runs script on the Ansible server, in this release's copy of deploy/. Bash echoes each command.
void onAnsible(String label, String script) {
  writeFile file: '.on-ansible.sh', text: "set -euxo pipefail\n${script}\n"
  withAnsibleSsh {
    sh label: label, script: """#!/bin/sh -e
echo "On the Ansible server (\$ANSIBLE_HOST), in ~/boardly-deploy/\$IMAGE_TAG:"
${SSH_TO_ANSIBLE} \\
  "cd ~/boardly-deploy/\$IMAGE_TAG && IMAGE_TAG='\$IMAGE_TAG' IMAGE_REPO='\${IMAGE_REPO:-}' ANSIBLE_NOCOLOR=1 bash -s" \\
  < .on-ansible.sh
"""
  }
}

void printSummary() {
  String text = "Summary of ${env.JOB_NAME} #${env.BUILD_NUMBER}:"
  for (String name in checksForThisBuild()) {
    Map result = results[name] ?: [status: 'ERROR', description: 'Did not run']
    String mark = [SUCCESS: 'PASS', FAILURE: 'FAIL', ERROR: 'SKIP'][result.status] ?: result.status
    text += "\n  [${mark}] ${name}: ${result.description}"
  }
  if (env.BRANCH_NAME != 'main') {
    text += '\n  Publishing and deploying only run on main, after a merge.'
  }
  echo text
}

pipeline {
  agent any

  options {
    // Creating a new server adds about 10 minutes.
    timeout(time: 60, unit: 'MINUTES')
    timestamps()
  }

  environment {
    COMPOSE_FILE = 'docker-compose.yml:docker-compose.ci.yml'
    COMPOSE_PROFILES = 'mail,e2e'
  }

  stages {
    stage('Install') {
      steps {
        script {
          for (String name in checksForThisBuild()) {
            report(name, 'PENDING', 'Queued')
          }
          sh label: 'Reset test results', script: 'rm -rf test-results && mkdir test-results'
          // Also generates the Prisma client (backend postinstall).
          npmIn('backend', 'ci --no-audit --no-fund')
          npmIn('frontend', 'ci --no-audit --no-fund')
        }
      }
    }

    stage('Lint & typecheck') {
      steps {
        // Keep going on failure so the unit tests still report their own result.
        catchError(buildResult: 'FAILURE', stageResult: 'FAILURE') {
          script {
            check {
              npmIn('backend', 'run lint')
              npmIn('backend', 'run typecheck')
              npmIn('frontend', 'run lint')
              npmIn('frontend', 'run typecheck')
            }
          }
        }
      }
    }

    stage('Unit tests') {
      steps {
        catchError(buildResult: 'FAILURE', stageResult: 'FAILURE') {
          script {
            check {
              npmIn('backend', 'test -- --reporter=default --reporter=junit --outputFile.junit=../test-results/backend-unit.xml')
              npmIn('frontend', 'test -- --reporter=default --reporter=junit --outputFile.junit=../test-results/frontend-unit.xml')
            }
          }
        }
      }
      post {
        always {
          junit allowEmptyResults: true, testResults: 'test-results/*-unit.xml'
        }
      }
    }

    stage('Build images') {
      when {
        expression { currentBuild.currentResult == 'SUCCESS' }
      }
      steps {
        script {
          // One Compose project per build, so builds never share containers or images.
          env.COMPOSE_PROJECT_NAME = "boardly-${env.BUILD_TAG}".toLowerCase().replaceAll(/[^a-z0-9_-]/, '-')
          check {
            // Docker's build cache grows with every change and once filled the disk, so cap it.
            sh label: 'Make room for the build', script: 'docker builder prune -f --keep-storage 3gb'
            // One at a time to stay within the CI machine's 2 GB of RAM.
            for (String service in ['backend', 'frontend', 'e2e']) {
              sh label: "Build the ${service} image", script: "docker compose build ${service}"
            }
          }
        }
      }
    }

    stage('Selenium E2E') {
      when {
        expression { currentBuild.currentResult == 'SUCCESS' }
      }
      steps {
        script {
          check {
            try {
              sh label: 'Start the app', script: 'docker compose up -d --wait db mailpit backend frontend'
              // Run as the Jenkins user so the JUnit report isn't owned by root.
              sh label: 'Run the Selenium suite',
                 script: 'E2E_UID=$(id -u) E2E_GID=$(id -g) docker compose run --rm e2e'
            } catch (e) {
              sh label: 'Container logs', script: 'docker compose logs --no-color --tail=200 || true'
              throw e
            }
          }
        }
      }
      post {
        always {
          junit allowEmptyResults: true, testResults: 'test-results/e2e.xml'
          // Free the memory before deploying. The images are kept for Publish images.
          sh label: 'Stop the app', script: 'docker compose down -v --remove-orphans || true'
        }
      }
    }

    stage('Publish images') {
      when {
        branch 'main'
        expression { currentBuild.currentResult == 'SUCCESS' }
      }
      steps {
        script {
          env.IMAGE_TAG = sh(script: 'git rev-parse --short=7 HEAD', returnStdout: true).trim()
          check {
            withCredentials([usernamePassword(credentialsId: 'dockerhub-creds',
                                              usernameVariable: 'DOCKERHUB_USER',
                                              passwordVariable: 'DOCKERHUB_TOKEN')]) {
              env.IMAGE_REPO = env.DOCKERHUB_USER
              // Push the exact images Selenium tested, tagged with the commit and as latest.
              sh label: 'Tag the tested images', script: '''
                for app in backend frontend; do
                  docker tag "$COMPOSE_PROJECT_NAME-$app" "$IMAGE_REPO/boardly-$app:$IMAGE_TAG"
                  docker tag "$COMPOSE_PROJECT_NAME-$app" "$IMAGE_REPO/boardly-$app:latest"
                done
              '''
              // Only print docker login's output (an unencrypted-storage warning) if it fails.
              sh label: 'Log in to Docker Hub', script: '''#!/bin/sh -e
                if ! out=$(echo "$DOCKERHUB_TOKEN" | docker login -u "$DOCKERHUB_USER" --password-stdin 2>&1); then
                  echo "$out"
                  exit 1
                fi
                echo "Logged in to Docker Hub as $DOCKERHUB_USER"
              '''
              try {
                sh label: 'Push the images', script: '''
                  for app in backend frontend; do
                    docker push --quiet "$IMAGE_REPO/boardly-$app:$IMAGE_TAG"
                    docker push --quiet "$IMAGE_REPO/boardly-$app:latest"
                  done
                '''
              } finally {
                sh label: 'Log out of Docker Hub', script: 'docker logout'
              }
            }
          }
        }
      }
      post {
        always {
          sh label: 'Remove the local tags', script: '''#!/bin/sh -e
            [ -n "${IMAGE_REPO:-}" ] || exit 0
            for app in backend frontend; do
              docker image rm "$IMAGE_REPO/boardly-$app:$IMAGE_TAG" "$IMAGE_REPO/boardly-$app:latest" >/dev/null 2>&1 || true
            done
          '''
        }
      }
    }

    // The deploy stages below run on the Ansible server.

    stage('Provision server') {
      when {
        branch 'main'
        expression { currentBuild.currentResult == 'SUCCESS' }
      }
      steps {
        script {
          check {
            withAnsibleSsh {
              sh label: 'Copy deploy/ to the Ansible server', script: """#!/bin/sh -e
                : "\${ANSIBLE_HOST:?Set ANSIBLE_HOST in Manage Jenkins > System > Global properties}"
                dir="boardly-deploy/\$IMAGE_TAG"
                echo "Copying deploy/ to \$SSH_USER@\$ANSIBLE_HOST:~/\$dir"
                # touch so the cleanup below, which sorts by time, sees this as the newest.
                tar -czf - -C deploy . | ${SSH_TO_ANSIBLE} "rm -rf ~/\$dir && mkdir -p ~/\$dir && tar -xzf - -C ~/\$dir && touch ~/\$dir"
                # Keep the last 5 releases.
                ${SSH_TO_ANSIBLE} 'cd ~/boardly-deploy && ls -1t | tail -n +6 | xargs -r rm -rf'
              """
            }
            onAnsible('Terraform apply', 'bash terraform/run.sh apply "$IMAGE_TAG"')
          }
        }
      }
    }

    stage('Configure server') {
      when {
        branch 'main'
        expression { currentBuild.currentResult == 'SUCCESS' }
      }
      steps {
        script {
          check {
            onAnsible('Install Kubernetes (k3s) with Ansible',
                      'cd ansible && ansible-playbook -i ~/.boardly/inventory.ini k8s-node.yml')
          }
        }
      }
    }

    stage('Run containers') {
      when {
        branch 'main'
        expression { currentBuild.currentResult == 'SUCCESS' }
      }
      steps {
        script {
          check {
            onAnsible('Deploy the images to Kubernetes with Ansible', '''
              cd ansible
              ansible-playbook -i ~/.boardly/inventory.ini deploy.yml \\
                -e "frontend_image=$IMAGE_REPO/boardly-frontend:$IMAGE_TAG" \\
                -e "backend_image=$IMAGE_REPO/boardly-backend:$IMAGE_TAG"
            ''')
          }
        }
      }
    }

    stage('Kubernetes orchestration') {
      when {
        branch 'main'
        expression { currentBuild.currentResult == 'SUCCESS' }
      }
      steps {
        script {
          check {
            onAnsible('Scale, self-heal and show the rollout history',
                      'cd ansible && ansible-playbook -i ~/.boardly/inventory.ini orchestrate.yml')
          }
        }
      }
    }
  }

  post {
    always {
      script {
        // Close checks that never ran so GitHub doesn't show them as pending forever.
        String why = currentBuild.currentResult == 'ABORTED' ? 'the build was aborted' : 'an earlier step failed'
        for (String name in checksForThisBuild()) {
          if (results[name]?.status == 'PENDING') {
            report(name, 'ERROR', "Did not run because ${why}")
          }
        }
        if (env.COMPOSE_PROJECT_NAME) {
          sh label: 'Remove the test containers and images', script: 'docker compose down -v --rmi local --remove-orphans || true'
        }
        try {
          printSummary()
        } catch (Exception e) {
          echo "Could not print the summary: ${e.message}"
        }
      }
    }
  }
}
