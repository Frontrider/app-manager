FROM node:24-alpine AS builder

ARG CINNY_VERSION=v5.0.3
ENV HUSKY=0

RUN apk add --no-cache curl tar \
    && mkdir -p /src \
    && curl -fsSL "https://github.com/cinnyapp/cinny/archive/refs/tags/${CINNY_VERSION}.tar.gz" \
    | tar -xz -C /src --strip-components=1

WORKDIR /src

RUN sed -i "s|base: '/'|base: '/cinny/'|" build.config.ts \
    && npm ci --no-audit --no-fund \
    && npm run build

FROM nginx:1.31.10-alpine

COPY --from=builder /src/dist /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf
