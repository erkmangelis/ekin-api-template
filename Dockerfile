# syntax=docker/dockerfile:1
# Multi-arch build: docker buildx build --platform linux/amd64,linux/arm64 .
# The SDK stage runs on the build machine's own architecture and cross-publishes for the target.

# Base images are pinned by digest, so a build gets the same bytes until Dependabot proposes the
# next .NET 10 patch (it keeps the tag and moves the digest).
FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:10.0@sha256:20ea3ff66cb468380b277c332b64cf816a385e44179a11f43fbd9385de4b0f60 AS build
ARG TARGETARCH
WORKDIR /src
COPY global.json Directory.Build.props Directory.Packages.props ./
COPY src/MyService.Analyzers/MyService.Analyzers.csproj src/MyService.Analyzers/
COPY src/MyService.Analyzers.CodeFixes/MyService.Analyzers.CodeFixes.csproj src/MyService.Analyzers.CodeFixes/
COPY src/MyService.Api/MyService.Api.csproj src/MyService.Api/
RUN dotnet restore src/MyService.Api/MyService.Api.csproj -a $TARGETARCH
COPY .editorconfig ./
COPY src/ src/
RUN dotnet publish src/MyService.Api/MyService.Api.csproj -c Release -a $TARGETARCH --no-restore -o /app/publish -p:UseAppHost=false

# Migration bundle: a single executable that applies pending migrations, run before the API starts.
FROM build AS bundle
ARG TARGETARCH
COPY .config/dotnet-tools.json .config/
RUN dotnet tool restore
RUN RID="linux-$([ "$TARGETARCH" = "amd64" ] && echo x64 || echo "$TARGETARCH")" \
    && dotnet ef migrations bundle --project src/MyService.Api --configuration Release --context AppDbContext \
       --target-runtime "$RID" --self-contained --output /app/efbundle

FROM mcr.microsoft.com/dotnet/runtime-deps:10.0@sha256:14ef568e29509363c849d0817d7cce71220d0c8b14d30911546320c956c09329 AS migrator
COPY --from=bundle /app/efbundle /app/efbundle
USER $APP_UID
ENTRYPOINT ["/app/efbundle"]

FROM mcr.microsoft.com/dotnet/aspnet:10.0@sha256:482bca7e7729e4a3231f67968b91a9ae167943e8d9f1c9b3e8f4ec0216c3afeb AS final
WORKDIR /app
ENV ASPNETCORE_HTTP_PORTS=8080
EXPOSE 8080
COPY --from=build /app/publish .
# Runs as the image's non-root "app" user.
USER $APP_UID
ENTRYPOINT ["dotnet", "MyService.Api.dll"]
