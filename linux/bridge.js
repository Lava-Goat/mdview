// SPDX-License-Identifier: AGPL-3.0-or-later
// The shared editor posts to a WebKit message handler during script startup.
// Buffer messages until Qt's asynchronous channel handshake has completed.
(() => {
    let receiver, serial = 0, loaded = false;
    const pending = [];
    const postMessage = message => {
        if (message.type === 'change' && !loaded) return;
        message.serial = serial;
        if (receiver) receiver.post(message);
        else pending.push(message);
    };
    window.webkit = {messageHandlers: {mdview: {postMessage}}};
    new QWebChannel(qt.webChannelTransport, channel => {
        receiver = channel.objects.editor;
        pending.splice(0).forEach(postMessage);
    });

    // A failed load can leave the previous ProseMirror state in the page.
    // Never return that text for a save of the new document.
    window.desktopDocument = {
        load(id, options) {
            serial = id;
            loaded = false;
            loaded = window.mdview.load(options);
            return loaded;
        },
        markdown(id) {
            return loaded && serial === id && window.mdview.getMarkdown();
        }
    };

    // Reuse the editor's own link validation and heading navigation for Ctrl+click.
    document.addEventListener('click', event => {
        if (event.ctrlKey && !event.metaKey && event.target.closest('.ProseMirror a[href]')) {
            event.preventDefault();
            event.stopImmediatePropagation();
            event.target.dispatchEvent(new MouseEvent('click', {
                bubbles: true, cancelable: true, metaKey: true
            }));
        }
    }, true);

    window.applyDesktopStyle = (settings, colors) => {
        const root = document.documentElement;
        window.mdview.setAppearance(settings);
        root.style.colorScheme = settings.theme;
        for (const [key, value] of Object.entries(colors))
            root.style.setProperty('--' + key, value);
        if (!document.getElementById('desktop-style')) {
            const style = document.createElement('style');
            style.id = 'desktop-style';
            style.textContent = `
                .image-error[hidden], .task-checkbox[hidden] { display: none }
                .ProseMirror :is(h1,h2,h3,h4,h5,h6,table) { font-family: system-ui, sans-serif }
                .ProseMirror :is(code,pre) { font-family: monospace }
                @media screen {
                    ::selection { color: var(--selected-ink) }
                    .ProseMirror .search-match { color: var(--ink) }
                    .ProseMirror .search-current { color: #232629; background: #f9c55b }
                }
                @media (prefers-reduced-motion: reduce) { html { scroll-behavior: auto } }
            `;
            document.head.appendChild(style);
        }
    };
})();
