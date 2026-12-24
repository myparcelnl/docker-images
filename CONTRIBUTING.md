# Contributing

## Rules

- **Every pull request has a GitHub issue.** Search the existing issues first. When no
  issue exists, open one, and then link it in the pull request with `Fixes #123`. The issue
  is where we agree on the problem before somebody reviews a solution.
- **Create your branch from `main`.**
- **Keep your pull request small and about one subject.** That makes it easier to review.
- **The title of the pull request is a [conventional commit]**, such as
  `fix(wordpress): show the WooCommerce logs`. We squash a pull request into one commit.
- **Report a security vulnerability in private.** Send an email to security@myparcel.nl, and do
  not open a public issue.
- **Please write in English**, so that everyone can understand it. An issue in Dutch is fine
  too.

## Set up the project

You need Docker with Docker Compose to build the images. For the tools that format the
files, you need Node.js and pnpm. `engines` and `devEngines` in `package.json` set the
versions. Do not use Volta. Its `yarn` does not go through corepack, so the
`packageManager` field in `package.json` does not stop it.

```shell
pnpm install
```

Format the YAML, Markdown and JSON files that you change with Prettier:

```shell
pnpm exec prettier --write <file>
```

## Build an image

To build the `php-xd` and `wordpress` images with the root `docker-compose.yml`, first
create `.env`:

```shell
cp .env.template .env
```

You can change `PHP_XD_PHP_VERSION`, `WP_VERSION` and `WP_PHP_VERSION` in the `.env` file
to change which versions of the images are built. After that, use Docker Compose to build
the images:

```shell
docker compose build
```

To build one image, give its name, for example `docker compose build php-xd`.

## Run the tests

This repository has no automated tests, and CI does not build an image for a pull request.
Build the image that you changed, and run a container from it. For example, for `php-xd`:

```shell
docker compose run --rm php-xd php -v
```

For `wordpress`, use the example in [`README.md`](README.md#run-a-shop) with the tag that
you built.

## Publish an image

The workflows in `.github/workflows/` publish the images:

- A push to `main` that changes a folder in `images/` schedules the build of that image.
  The build starts at the next daily run of `schedule-trigger.yml`.
- `php-xd` is also built every Monday. The `wordpress` images follow every successful
  `php-xd` build.

Do not run `Build php-xd images` or `Build wordpress images` from another branch than
`main`. That run also overwrites the tags that users pull.

## Add an image or a PHP version

- A new image that builds on `php-xd` needs the same `workflow_run` trigger as
  `build-wordpress.yml`.
- Name the workflow of a new image `build-<image>.yml`, and add the image to the lists in
  `schedule.yml` and `schedule-trigger.yml`.
- The PHP versions are listed in `build-php-xd.yml`, `build-wordpress.yml`,
  `cleanup-ghcr.yml` and `README.md`. Change them together.
- Every Monday `cleanup-ghcr.yml` deletes the untagged versions of the `php-xd` and
  `wordpress` packages. It also deletes each `wordpress` tag that no workflow builds
  anymore, and the `php-xd` tags that match the pattern in that file. When you remove a PHP
  version, add its `php-xd` tag to that pattern.

## Using Claude

`.claude/settings.json` turns on the Claude Code plugin `external-integrations-basekit` for
MyParcel developers. Only they can read the repository that holds it. For everyone else,
Claude Code cannot load the plugin and works without it.

[conventional commit]: https://www.conventionalcommits.org/en/v1.0.0/#summary
