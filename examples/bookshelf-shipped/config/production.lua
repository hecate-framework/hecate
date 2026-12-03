-- Configuration of the production environment (the default one): several
-- workers, a bound on the connections, a grace period shorter than the stop
-- timeout of the platform. The address and the secrets of the deployment
-- come from HECATE_* variables.
return {
  http = { max_connections = 800 },
  server = { workers = "auto", grace_timeout = 20 },
}
