# syntax=docker/dockerfile:1
# Grooly in one small image: the server, the web player, ffmpeg, and yt-dlp with the small JavaScript engine it needs.
#   docker build -t grooly server

FROM --platform=$BUILDPLATFORM node:26-alpine3.25 AS web
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY web ./
RUN npm run build

# Go builds for the other processor by itself, so nothing slow is emulated here.
FROM --platform=$BUILDPLATFORM golang:1.27-alpine3.25 AS server
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . ./
COPY --from=web /web/dist ./web/dist
ARG TARGETOS TARGETARCH VERSION=""
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w ${VERSION:+-X grooly/api.Version=$VERSION}" -o /grooly .

# /data is open to every user inside, so that Grooly can run as the owner of your music, whoever that is.
FROM alpine:3.25
RUN apk add --no-cache ca-certificates ffmpeg quickjs yt-dlp \
 && addgroup -g 1000 grooly && adduser -D -H -u 1000 -G grooly grooly \
 && install -d -o grooly -g grooly -m 1777 /data && install -d /music
COPY --from=server /grooly /usr/local/bin/grooly
COPY LICENSE /usr/share/licenses/grooly/LICENSE
ENV GROOLY_DATA=/data GROOLY_MUSIC=/music GROOLY_ADDR=:1971 GROOLY_CONTAINER=1
USER 1000:1000
VOLUME /data
EXPOSE 1971
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --start-interval=1s CMD ["grooly", "-health"]
ENTRYPOINT ["grooly"]
