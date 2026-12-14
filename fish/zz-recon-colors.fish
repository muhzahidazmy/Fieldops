# Fieldops · RECON theme: fish syntax colours for a dark terminal, following the shell theme.
# Sourced at the end of config.fish, after permen-terminal.fish, so it wins over older palettes.
# Only active while Fieldops is installed (~/.config/niri/rice-active.kdl exists).
status is-interactive; or return
test -L ~/.config/niri/rice-active.kdl; or return

function __recon_colors
set -l t (cat ~/.cache/recon/theme 2>/dev/null; or echo recon)

if test "$t" = redacted
    # ink #141110 · bone #E8E2D6 · redline #E5322D · ochre #D9A441 · sage #8FB8A8
    set -g fish_color_normal E8E2D6
    set -g fish_color_command F6F2EA --bold
    set -g fish_color_keyword D9A441
    set -g fish_color_param C9C1B4
    set -g fish_color_option 9A8E80
    set -g fish_color_quote 8FB8A8
    set -g fish_color_redirection D9A441
    set -g fish_color_end 9A8E80
    set -g fish_color_operator D9A441
    set -g fish_color_escape E8BF6A
    set -g fish_color_comment 74675D --italics
    set -g fish_color_error FF5A4F --underline
    set -g fish_color_autosuggestion 7A6D62
    set -g fish_color_valid_path --underline
    set -g fish_color_cwd E8E2D6
    set -g fish_color_cwd_root FF5A4F
    set -g fish_color_user E5322D
    set -g fish_color_host E8E2D6
    set -g fish_color_host_remote D9A441
    set -g fish_color_status FF5A4F
    set -g fish_color_cancel FF5A4F
    set -g fish_color_selection F6F2EA --background=3A322D
    set -g fish_color_search_match --background=3A322D
    set -g fish_color_history_current --bold
    set -g fish_pager_color_completion E8E2D6
    set -g fish_pager_color_description 9A8E80
    set -g fish_pager_color_prefix E5322D --bold
    set -g fish_pager_color_progress 9A8E80
    set -g fish_pager_color_selected_background --background=3A322D
    set -g fish_pager_color_background
    set -g fish_pager_color_secondary_background
    set -g fish_pager_color_secondary_completion
    set -g fish_pager_color_secondary_description
    set -g fish_pager_color_secondary_prefix
    set -g fish_pager_color_selected_completion F6F2EA --bold
    set -g fish_pager_color_selected_description A89C8E
    set -g fish_pager_color_selected_prefix FF5A4F --bold --underline
else
    # void #0A0C0B · fg #D7DED9 · signal #B8F35A · amber #FFB020 · net #5CE1E6
    set -g fish_color_normal D7DED9
    set -g fish_color_command B8F35A
    set -g fish_color_keyword 5CE1E6
    set -g fish_color_param D7DED9
    set -g fish_color_option AEB8B2
    set -g fish_color_quote FFC857
    set -g fish_color_redirection 5CE1E6
    set -g fish_color_end 8A978F
    set -g fish_color_operator 5CE1E6
    set -g fish_color_escape FFB020
    set -g fish_color_comment 74827A --italics
    set -g fish_color_error FF4D4D --underline
    set -g fish_color_autosuggestion 64726A
    set -g fish_color_valid_path --underline
    set -g fish_color_cwd B8F35A
    set -g fish_color_cwd_root FF4D4D
    set -g fish_color_user B8F35A
    set -g fish_color_host D7DED9
    set -g fish_color_host_remote FFB020
    set -g fish_color_status FF4D4D
    set -g fish_color_cancel FF4D4D
    set -g fish_color_selection 0A0C0B --background=B8F35A
    set -g fish_color_search_match --background=2A332E
    set -g fish_color_history_current --bold
    set -g fish_pager_color_completion D7DED9
    set -g fish_pager_color_description 8A978F
    set -g fish_pager_color_prefix B8F35A --bold
    set -g fish_pager_color_progress 8A978F
    set -g fish_pager_color_selected_background --background=2A332E
    set -g fish_pager_color_background
    set -g fish_pager_color_secondary_background
    set -g fish_pager_color_secondary_completion
    set -g fish_pager_color_secondary_description
    set -g fish_pager_color_secondary_prefix
    set -g fish_pager_color_selected_completion F0F4F1 --bold
    set -g fish_pager_color_selected_description 8A978F
    set -g fish_pager_color_selected_prefix B8F35A --bold --underline
end
end

__recon_colors
# permen-terminal.fish re-applies its palette whenever the terminal reports dark/light
# (after startup). Take over that hook so RECON colours survive it.
function __permen_terminal_colors --on-variable fish_terminal_color_theme
    __recon_colors
end
