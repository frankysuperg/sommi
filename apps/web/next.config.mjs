export default {
  poweredByHeader: false,
  devIndicators: false,
  transpilePackages: ['@sommi/db'],
  serverExternalPackages: ['pg', 'ioredis'],
  experimental: { cpus: 1 },
  logging: { incomingRequests: false }
}
