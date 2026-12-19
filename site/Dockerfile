# The utopia-world.dev landing page. Build from the repo root, since the page
# copies trust anchors from pki/:
#   docker build -f site/Dockerfile -t utopia-site .
FROM node:22-bookworm-slim AS build
WORKDIR /repo/site
COPY site/package.json site/package-lock.json ./
RUN npm ci
COPY pki /repo/pki
COPY site/ ./
RUN npm run build

FROM nginxinc/nginx-unprivileged:1.27-alpine
COPY site/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /repo/site/dist /usr/share/nginx/html
EXPOSE 8080
