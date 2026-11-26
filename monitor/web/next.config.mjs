/** @type {import('next').NextConfig} */
const nextConfig = {
  // Self-hosting: emits .next/standalone with a minimal server and only the
  // traced node_modules, so the VPS needs Node and nothing else - no npm install.
  output: 'standalone',
  experimental: { serverComponentsExternalPackages: ['@electric-sql/pglite', 'pg'] },
  poweredByHeader: false,
};
export default nextConfig;
