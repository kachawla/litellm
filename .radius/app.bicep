extension radius

param environment string

@secure()
param postgresDbPassword string

@secure()
param litellmMasterKey string

@secure()
param registryUsername string

@secure()
param registryPassword string

var postgresUsername = 'myadmin'

resource litellmApp 'Radius.Core/applications@2025-08-01-preview' = {
  name: 'litellm'
  properties: {
    environment: environment
  }
}

resource litellmImage 'Radius.Compute/containerImages@2025-08-01-preview' = {
  name: 'litellm-image'
  properties: {
    environment: environment
    application: litellmApp.id
    codeReference: 'Dockerfile#L1'
    build: {
      source: 'git::https://github.com/kachawla/litellm.git?ref=fff524bb2e0f643705e3a5c19185a965f4fd3ef1'
      platforms: [
        'linux/amd64'
      ]
    }
  }
  dependsOn: [
    registryCreds
  ]
}

resource postgresDb 'Radius.Data/postgreSqlDatabases@2025-08-01-preview' = {
  name: 'db'
  properties: {
    environment: environment
    application: litellmApp.id
    codeReference: 'docker-compose.yml#L44'
    database: 'litellm'
    username: postgresUsername
    password: postgresDbPassword
  }
}

resource llmModel 'Radius.AI/models@2025-08-01-preview' = {
  name: 'llm'
  properties: {
    environment: environment
    application: litellmApp.id
    codeReference: 'litellm/llms/openai/openai.py#L378'
  }
}

resource litellmSecrets 'Radius.Security/secrets@2025-08-01-preview' = {
  name: 'litellm-secrets'
  properties: {
    environment: environment
    application: litellmApp.id
    codeReference: 'schema.prisma#L3'
    data: {
      databaseUrl: {
        value: 'postgresql://${uriComponent(postgresUsername)}:${uriComponent(postgresDbPassword)}@${postgresDb.properties.host}:${postgresDb.properties.port}/${uriComponent(postgresDb.properties.database)}?sslmode=require&sslaccept=strict&sslcert=/etc/ssl/rds/postgres/ca.pem'
      }
      masterKey: {
        value: litellmMasterKey
      }
    }
  }
}

resource registryCreds 'Radius.Security/secrets@2025-08-01-preview' = {
  name: 'radius-ghcr-registry-creds'
  properties: {
    environment: environment
    application: litellmApp.id
    codeReference: '.radius/app.bicep'
    data: {
      username: {
        value: registryUsername
      }
      password: {
        value: registryPassword
      }
    }
  }
}

resource litellmContainer 'Radius.Compute/containers@2025-08-01-preview' = {
  name: 'litellm'
  properties: {
    environment: environment
    application: litellmApp.id
    codeReference: 'litellm/proxy/proxy_cli.py#L826'
    connections: {
      db: {
        source: postgresDb.id
        disableDefaultEnvVars: true
      }
      llm: {
        source: llmModel.id
        disableDefaultEnvVars: true
      }
    }
    volumes: {
      postgresDbCa: {
        secretName: '${length(postgresDb.name) <= 43 && postgresDb.name == toLower(postgresDb.name) ? postgresDb.name : '${toLower(take(postgresDb.name, 29))}-${uniqueString(postgresDb.name)}'}-postgresql-rds-ca'
      }
    }
    containers: {
      litellm: {
        image: litellmImage.properties.imageReference
        args: [
          '--port'
          '4000'
          '--model'
          'bedrock/${llmModel.properties.model}'
        ]
        env: {
          DATABASE_URL: {
            valueFrom: {
              secretKeyRef: {
                secretName: litellmSecrets.name
                key: 'databaseUrl'
              }
            }
          }
          LITELLM_MASTER_KEY: {
            valueFrom: {
              secretKeyRef: {
                secretName: litellmSecrets.name
                key: 'masterKey'
              }
            }
          }
          STORE_MODEL_IN_DB: {
            value: 'True'
          }
          AWS_REGION_NAME: {
            value: llmModel.properties.region
          }
        }
        volumeMounts: [
          {
            volumeName: 'postgresDbCa'
            mountPath: '/etc/ssl/rds/postgres'
          }
        ]
        livenessProbe: {
          httpGet: {
            path: '/health/liveliness'
            port: 4000
          }
          initialDelaySeconds: 40
          periodSeconds: 30
          timeoutSeconds: 10
          failureThreshold: 3
        }
        ports: {
          http: {
            containerPort: 4000
          }
        }
      }
    }
  }
}
