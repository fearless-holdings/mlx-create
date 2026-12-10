# MLX Create Pro waitlist site

The static site served by GitHub Pages from this `gh-pages` branch at <https://fearless-holdings.github.io/mlx-create/>. It is plain HTML and CSS with no build step and no JavaScript.

| File | Purpose |
|---|---|
| `index.html` | The MLX Create Pro waitlist page |
| `thanks.html` | Buttondown sends people here after they submit the form ("Check your inbox") |
| `confirmed.html` | Buttondown sends people here after they confirm their email ("You're on the list") |
| `assets/site.css` | The styles. Colours follow the app's design tokens: Safelight `#C8401A` and the studio greys |
| `assets/shots/` | App screenshots in light and dark, captured from a Release build |
| `.nojekyll` | Tells Pages to serve the files as they are |

## Buttondown

The form posts straight to Buttondown's `embed-subscribe` endpoint as a normal HTML form submission. Do not change it to `fetch`, because Buttondown may need to show a CAPTCHA or a validation page.

Setup:

1. The Buttondown newsletter is <https://buttondown.com/mlx-create>. If its username changes, change the form `action` in `index.html`.
2. In Buttondown settings, turn on double opt-in.
3. Set the redirect after subscribing to `https://fearless-holdings.github.io/mlx-create/thanks.html`.
4. Set the redirect after confirming to `https://fearless-holdings.github.io/mlx-create/confirmed.html`.

## Preview locally

```sh
python3 -m http.server 8787 --bind 127.0.0.1
```

Then open <http://127.0.0.1:8787/>. Check both appearances, and a narrow window.

## Publishing

In the repository settings, under Pages, set the source to "Deploy from a branch", the branch to `gh-pages`, and the folder to `/ (root)`. Pages only serves a public repository on the free plan. If the repository is recreated, push this branch to the new repository and turn Pages on there again.
