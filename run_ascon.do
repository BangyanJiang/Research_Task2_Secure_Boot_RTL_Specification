vlib work
vlog -sv -timescale=1ns/1ps ascon_verify.sv tb_ascon_verify.sv
vsim -wlf ascon_verify.wlf tb_ascon_verify +SEED=1
add wave *
add wave /tb_ascon_verify/u_verify/state
add wave /tb_ascon_verify/u_verify/round_count
add wave /tb_ascon_verify/u_verify/bytes_remaining
add wave -hex /tb_ascon_verify/u_verify/computed_tag
add wave /tb_ascon_verify/u_verify/tag_match
run -all