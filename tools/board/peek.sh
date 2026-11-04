# On the board: peek.sh ADDR...: machine peeks (MACH_PEEK), retried past
# pc-run's polling of the same register
for a in "$@"; do
  v=""
  for i in $(seq 200); do
    pcctl poke 0xe0 $a; x=$(pcctl peek 0xe0); y=$(pcctl peek 0xe4); z=$(pcctl peek 0xe0)
    if [ "$x" = "$z" ] && [ $((x)) = $((a)) ]; then v=$y; break; fi
  done
  printf '%s %s\n' $a "${v:-?}"
done
