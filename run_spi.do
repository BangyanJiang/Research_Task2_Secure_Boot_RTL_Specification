vlib work
vlog -sv -timescale=1ns/1ps spi_master.sv spi_flash_model.sv tb_spi_system.sv
vsim -wlf spi_system.wlf tb_spi_system
add wave *
add wave /tb_spi_system/u_master/state
add wave /tb_spi_system/u_master/phase
run -all