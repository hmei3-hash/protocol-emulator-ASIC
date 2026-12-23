# The repair does not fix the slew at SRAM pin A_DIN[2]: put a buffer into that net.
insert_buffer -buffer_cell sg13g2_buf_4 -net [get_nets -of_objects [get_pins u_rec.u_mem.sram/A_DIN\[2\]]] -buffer_name eco_din2 -location {107 198}
detailed_placement
check_placement -verbose
