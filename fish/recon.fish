# Fieldops · RECON theme: fish integration (installed as ~/.config/fish/conf.d/recon.fish).
# Prompt (starship), greeting (fastfetch card) and syntax colours follow the shell theme
# (~/.cache/recon/theme: recon|redacted). Active only while Fieldops is installed.
status is-interactive; or return
set -l __recon_cfg (set -q XDG_CONFIG_HOME[1]; and echo $XDG_CONFIG_HOME; or echo ~/.config)
test -L $__recon_cfg/niri/rice-active.kdl; or return

function __recon_theme
    cat (set -q XDG_CACHE_HOME[1]; and echo $XDG_CACHE_HOME; or echo ~/.cache)/recon/theme 2>/dev/null; or echo recon
end

# ---- prompt: starship with the theme's config
if command -q starship; and not set -q STARSHIP_CONFIG
    set -l t (__recon_theme)
    test -f $__recon_cfg/starship-$t.toml; and set -gx STARSHIP_CONFIG $__recon_cfg/starship-$t.toml
    # init here unless the user's config.fish already does it
    if not grep -qs 'starship init fish' $__recon_cfg/fish/config.fish
        starship init fish | source
        functions -q enable_transience; and enable_transience
    end
    if not functions -q starship_transient_prompt_func
        function starship_transient_prompt_func
            set -l s $status
            set -q STARSHIP_CMD_STATUS[1]; and set s $STARSHIP_CMD_STATUS
            set -l mark ❯
            string match -q '*starship-redacted.toml' -- "$STARSHIP_CONFIG"; and set mark §
            if test "$s" -eq 0
                printf '%s%s%s ' (set_color --bold) $mark (set_color normal)
            else
                printf '%s✗%s ' (set_color red --bold) (set_color normal)
            end
        end
    end
end

# ---- greeting: the theme's fastfetch card
function fish_greeting --description 'RECON system card'
    isatty stdout; or return
    set -q SSH_CONNECTION; and return
    command -q fastfetch; or return
    printf '\n'
    command fastfetch -c (set -q XDG_CONFIG_HOME[1]; and echo $XDG_CONFIG_HOME; or echo ~/.config)/fastfetch/(__recon_theme).jsonc
    printf '\n'
end

# ---- colours: applied on the first prompt, i.e. after config.fish, so they win over older palettes
function __recon_colors_once --on-event fish_prompt
    functions -e __recon_colors_once
    set -l f (set -q XDG_CONFIG_HOME[1]; and echo $XDG_CONFIG_HOME; or echo ~/.config)/fish/recon-colors.fish
    test -f $f; and source $f
end
