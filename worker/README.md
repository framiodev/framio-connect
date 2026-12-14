# Framio Connect — Free Cloudflare Workers Relay

Zero-cost internet relay & Mobile PWA host for Framio Connect (uses Cloudflare Workers + Durable Objects free tier: 100,000 requests/day, \$0/month).

## Deploy in 2 minutes

```bash
cd worker
npx wrangler login
npx wrangler deploy
```

Wrangler will print your URL, e.g.:
`https://framio-connect-relay.<your-subdomain>.workers.dev`

Paste that URL into **Framio Connect → Remote → Internet Relay URL**, turn on **Internet Relay**, and open the same URL on your phone from anywhere!
