// @ts-check
import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import { satteri } from '@astrojs/markdown-satteri';
import starlightLinksValidator from 'starlight-links-validator';
import { baseLinks } from './src/plugins/base-links.mjs';

// The address is one setting: the repository variable PAGES_DOMAIN (docs/website.md).
// Set (for example pullwatch.net), the site lives at https://<domain>/; empty, at the
// project page of the repository it is built in (GITHUB_REPOSITORY in Actions), so
// https://alessandro823.github.io/pullwatch/, or a fork's own page for a preview.
const domain = process.env.PAGES_DOMAIN?.trim();
const [owner, name] = (process.env.GITHUB_REPOSITORY || 'alessandro823/pullwatch').toLowerCase().split('/');
const site = domain ? `https://${domain}` : `https://${owner}.github.io`;
const base = domain ? '/' : `/${name}`;
const baseSlash = base.endsWith('/') ? base : `${base}/`;

export const repository = 'https://github.com/alessandro823/pullwatch';

export default defineConfig({
	site,
	base,
	trailingSlash: 'always',
	markdown: {
		// Links in the Markdown pages are written from the site root (/using/menu/) and get
		// the base here, so they work at both addresses.
		processor: satteri({ hastPlugins: [baseLinks(base)] }),
	},
	integrations: [
		starlight({
			title: 'Pullwatch',
			description:
				'A macOS menu bar app that tells you about new pull requests, tags and releases on GitHub, Azure DevOps, GitLab, Bitbucket, Codeberg, Forgejo and Gitea, and checks your repositories for outdated runtimes, packages and known vulnerabilities.',
			logo: { src: './src/assets/pullwatch-logo.png', alt: '' },
			favicon: '/favicon.png',
			head: [
				{ tag: 'link', attrs: { rel: 'apple-touch-icon', href: `${baseSlash}apple-touch-icon.png` } },
				{ tag: 'meta', attrs: { property: 'og:image', content: `${site}${baseSlash}og.png` } },
				{ tag: 'meta', attrs: { property: 'og:image:width', content: '1200' } },
				{ tag: 'meta', attrs: { property: 'og:image:height', content: '630' } },
				{ tag: 'meta', attrs: { property: 'og:image:alt', content: 'The Pullwatch app icon' } },
			],
			// English is the root locale (no /en/ in the address) and the fallback. Dutch, German
			// and French live in src/content/docs/<locale>/ under the same slugs, so the language
			// picker and the hreflang links map every page to its translation.
			defaultLocale: 'root',
			locales: {
				root: { label: 'English', lang: 'en' },
				nl: { label: 'Nederlands', lang: 'nl' },
				de: { label: 'Deutsch', lang: 'de' },
				fr: { label: 'Français', lang: 'fr' },
			},
			social: [
				{ icon: 'github', label: 'Pullwatch on GitHub', href: repository },
				{ icon: 'heart', label: 'Sponsor Pullwatch', href: 'https://github.com/sponsors/alessandro823' },
			],
			editLink: { baseUrl: `${repository}/edit/main/site/` },
			customCss: ['./src/styles/custom.css'],
			credits: false,
			// Structured data (JSON-LD) for search engines and AI assistants: the app on the
			// landing page, the questions on the FAQ.
			routeMiddleware: './src/structuredData.ts',
			sidebar: [
				{
					label: 'Getting started',
					translations: { nl: 'Aan de slag', de: 'Erste Schritte', fr: 'Prise en main' },
					items: [
						{ slug: 'getting-started/install' },
						{ slug: 'getting-started/accounts' },
						{ slug: 'getting-started/permissions' },
					],
				},
				{
					label: 'Using Pullwatch',
					translations: { nl: 'Pullwatch gebruiken', de: 'Pullwatch verwenden', fr: 'Utiliser Pullwatch' },
					items: [
						{ slug: 'using/menu' },
						{ slug: 'using/pull-requests-and-tags' },
						{ slug: 'using/branches' },
						{ slug: 'using/repositories' },
						{ slug: 'using/dependencies' },
						{ slug: 'using/packages' },
						{ slug: 'using/security' },
						{ slug: 'using/notifications' },
						{ slug: 'using/statistics' },
						{ slug: 'using/keyboard-shortcuts' },
					],
				},
				{
					label: 'Reference',
					translations: { nl: 'Naslag', de: 'Referenz', fr: 'Référence' },
					items: [
						{ slug: 'privacy' },
						{ slug: 'acknowledgements' },
						{ slug: 'support' },
						{ slug: 'agents' },
						{ slug: 'faq' },
						{ slug: 'troubleshooting' },
						{ slug: 'maintainers' },
					],
				},
			],
			// Every page is translated: a link to a fallback page or to a page in another
			// language fails the build.
			plugins: [starlightLinksValidator({ errorOnInconsistentLocale: true })],
		}),
	],
});
