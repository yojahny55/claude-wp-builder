- **A generated Tailwind header could ship a dead menu button.** The starter's script finds the
  mobile menu by `.menu-toggle` and `.mobile-menu`, and `/wp-header` named neither, while the
  demo's button is `.header__hamburger`. The menu, its Escape key and its focus trap worked only
  when the agent happened to read the script and adapt one side to the other. The two classes are
  now part of the header contract, on the building and on the styling dispatch, and
  `/wp-header` compiles the script when the header build had to change it.
