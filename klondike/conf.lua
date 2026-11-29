function love.conf(t)
    t.identity = "vim-solitaire"     -- save folder name: settings and stats are stored here
    t.window.title = "Solitaire (vim keys) - Love2D Prototype"
    t.window.width = 1280
    t.window.height = 720
    t.window.minwidth = 640          -- stops the window being squashed to an unusable size
    t.window.minheight = 360
    t.window.resizable = true
    t.window.highdpi = true
    t.window.msaa = 4                -- smoother card edges (Multi-Sample Anti-Aliasing)
    t.window.vsync = 1
end
