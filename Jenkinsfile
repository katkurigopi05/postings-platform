pipeline {
    agent { label 'local-mac' }

    options {
        skipDefaultCheckout()
        disableConcurrentBuilds()
        timeout(time: 15, unit: 'MINUTES')
    }

    parameters {
        string(name: 'SOURCE_REPO', defaultValue: '', description: 'Absolute path to the local postings-platform Git checkout')
    }

    environment {
        CLUSTER_NAME = 'postings'
        NAMESPACE = 'platform'
        IMAGE_TAG = "jenkins-${BUILD_NUMBER}"
    }

    stages {
        stage('Checkout') {
            steps {
                dir('source') {
                    deleteDir()
                    sh '''
                        case "$SOURCE_REPO" in
                            /*) ;;
                            *) echo "SOURCE_REPO must be an absolute local path."; exit 1 ;;
                        esac
                        test -e "$SOURCE_REPO/.git"
                        git clone --no-local -- "$SOURCE_REPO" .
                    '''
                }
            }
        }

        stage('Test') {
            steps {
                dir('source') {
                    sh '''
                        python3 -m venv .venv
                        .venv/bin/python -m pip install -r app/requirements.txt
                        .venv/bin/python -m pytest --junitxml=test-results.xml
                    '''
                }
            }
        }

        stage('Build and load') {
            steps {
                dir('source') {
                    sh '''
                        docker build -t "postings-api:$IMAGE_TAG" app
                        kind load docker-image "postings-api:$IMAGE_TAG" --name "$CLUSTER_NAME"
                    '''
                }
            }
        }

        stage('Deploy') {
            steps {
                dir('source') {
                    sh '''
                        umask 077
                        kind get kubeconfig --name "$CLUSTER_NAME" > kubeconfig
                        helm --kubeconfig kubeconfig upgrade --install postings-api charts/postings-api \
                            --namespace "$NAMESPACE" --reset-then-reuse-values \
                            --set-string image.tag="$IMAGE_TAG" --atomic --timeout 120s
                    '''
                }
            }
        }

        stage('Smoke test') {
            steps {
                dir('source') {
                    sh '''
                        kubectl --kubeconfig kubeconfig -n "$NAMESPACE" port-forward \
                            --address 127.0.0.1 service/postings-api 8092:8080 > port-forward.log 2>&1 &
                        forward_pid=$!
                        trap 'kill "$forward_pid" 2>/dev/null || true' EXIT

                        for attempt in 1 2 3 4 5 6 7 8 9 10; do
                            kill -0 "$forward_pid" 2>/dev/null || break
                            if grep -q 'Forwarding from 127.0.0.1:8092' port-forward.log &&
                                curl --fail --silent --show-error --max-time 2 http://127.0.0.1:8092/healthz; then
                                exit 0
                            fi
                            sleep 1
                        done
                        cat port-forward.log
                        exit 1
                    '''
                }
            }
        }
    }

    post {
        always {
            junit testResults: 'source/test-results.xml', allowEmptyResults: true
            archiveArtifacts artifacts: 'source/test-results.xml', allowEmptyArchive: true
        }
        cleanup {
            sh 'rm -f source/kubeconfig'
        }
    }
}
