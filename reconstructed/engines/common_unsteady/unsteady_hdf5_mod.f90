module unsteady_hdf5_mod
  use iso_c_binding
  implicit none

  interface
    integer(c_int32_t) function un_h5_open(path, path_len, rw) bind(C, name='un_h5_open')
      import :: c_char, c_int32_t
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: path_len, rw
    end function un_h5_open

    subroutine un_h5_close(fid) bind(C, name='un_h5_close')
      import :: c_int32_t
      integer(c_int32_t), value :: fid
    end subroutine un_h5_close

    integer(c_int32_t) function un_h5_exists(fid, path, path_len) bind(C, name='un_h5_exists')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, path_len
      character(kind=c_char), intent(in) :: path(*)
    end function un_h5_exists

    integer(c_int32_t) function un_h5_read_attr_str_at(fid, obj, olen, attr, alen, out_str, out_len, idx) &
         bind(C, name='un_h5_read_attr_str_at')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, olen, alen, out_len, idx
      character(kind=c_char), intent(in) :: obj(*), attr(*)
      character(kind=c_char), intent(out) :: out_str(*)
    end function un_h5_read_attr_str_at

    integer(c_int32_t) function un_h5_read_attr_i32(fid, obj, olen, attr, alen, val) &
         bind(C, name='un_h5_read_attr_i32')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, olen, alen
      character(kind=c_char), intent(in) :: obj(*), attr(*)
      integer(c_int32_t), intent(out) :: val
    end function un_h5_read_attr_i32

    integer(c_int32_t) function un_h5_read_attr_f64_at(fid, obj, olen, attr, alen, val, idx) &
         bind(C, name='un_h5_read_attr_f64_at')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, olen, alen, idx
      character(kind=c_char), intent(in) :: obj(*), attr(*)
      real(c_double), intent(out) :: val
    end function un_h5_read_attr_f64_at

    integer(c_int32_t) function un_h5_ds_dims(fid, ds, dlen, ndims, d0, d1) &
         bind(C, name='un_h5_ds_dims')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, dlen
      character(kind=c_char), intent(in) :: ds(*)
      integer(c_int32_t), intent(out) :: ndims, d0, d1
    end function un_h5_ds_dims

    integer(c_int32_t) function un_h5_read_i32(fid, ds, dlen, buf, max_n) &
         bind(C, name='un_h5_read_i32')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, dlen, max_n
      character(kind=c_char), intent(in) :: ds(*)
      integer(c_int32_t), intent(out) :: buf(*)
    end function un_h5_read_i32

    integer(c_int32_t) function un_h5_read_f32(fid, ds, dlen, buf, max_n) &
         bind(C, name='un_h5_read_f32')
      import :: c_char, c_int32_t, c_float
      integer(c_int32_t), value :: fid, dlen, max_n
      character(kind=c_char), intent(in) :: ds(*)
      real(c_float), intent(out) :: buf(*)
    end function un_h5_read_f32

    integer(c_int32_t) function un_h5_read_f64(fid, ds, dlen, buf, max_n) &
         bind(C, name='un_h5_read_f64')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, dlen, max_n
      character(kind=c_char), intent(in) :: ds(*)
      real(c_double), intent(out) :: buf(*)
    end function un_h5_read_f64

    integer(c_int32_t) function un_h5_read_xs_attrs(fid, nxs, river, reach, rs, name, &
         len_lob, len_ch, len_rob, contr, expan) bind(C, name='un_h5_read_xs_attrs')
      import :: c_char, c_int32_t, c_float
      integer(c_int32_t), value :: fid, nxs
      character(kind=c_char), intent(out) :: river(*), reach(*), rs(*), name(*)
      real(c_float), intent(out) :: len_lob(*), len_ch(*), len_rob(*), contr(*), expan(*)
    end function un_h5_read_xs_attrs

    integer(c_int32_t) function un_h5_read_sa_attrs(fid, nsa, names, modes, avg_area, min_elev) &
         bind(C, name='un_h5_read_sa_attrs')
      import :: c_char, c_int32_t, c_float
      integer(c_int32_t), value :: fid, nsa
      character(kind=c_char), intent(out) :: names(*), modes(*)
      real(c_float), intent(out) :: avg_area(*), min_elev(*)
    end function un_h5_read_sa_attrs

    integer(c_int32_t) function un_h5_read_struct_attrs(fid, nst, stype, river, reach, rs, &
         us_type, us_sa, ds_type, ds_sa, weir_coef, weir_min_el, weir_width) &
         bind(C, name='un_h5_read_struct_attrs')
      import :: c_char, c_int32_t, c_float
      integer(c_int32_t), value :: fid, nst
      character(kind=c_char), intent(out) :: stype(*), river(*), reach(*), rs(*)
      character(kind=c_char), intent(out) :: us_type(*), us_sa(*), ds_type(*), ds_sa(*)
      real(c_float), intent(out) :: weir_coef(*), weir_min_el(*), weir_width(*)
    end function un_h5_read_struct_attrs

    integer(c_int32_t) function un_h5_read_struct_profiles(fid, nst, prof_min_elev, prof_len) &
         bind(C, name='un_h5_read_struct_profiles')
      import :: c_int32_t, c_float
      integer(c_int32_t), value :: fid, nst
      real(c_float), intent(out) :: prof_min_elev(*), prof_len(*)
    end function un_h5_read_struct_profiles

    integer(c_int32_t) function un_h5_read_struct_hyd(fid, nst, culv_shape, culv_nbar, &
         culv_rise, culv_span, culv_len, culv_mann, culv_ke, culv_kx, culv_z_us, culv_z_ds, &
         br_bed_z, br_low_chord, br_width, br_area, br_cd) bind(C, name='un_h5_read_struct_hyd')
      import :: c_int32_t, c_float
      integer(c_int32_t), value :: fid, nst
      integer(c_int32_t), intent(out) :: culv_shape(*), culv_nbar(*)
      real(c_float), intent(out) :: culv_rise(*), culv_span(*), culv_len(*), culv_mann(*)
      real(c_float), intent(out) :: culv_ke(*), culv_kx(*), culv_z_us(*), culv_z_ds(*)
      real(c_float), intent(out) :: br_bed_z(*), br_low_chord(*), br_width(*), br_area(*), br_cd(*)
    end function un_h5_read_struct_hyd

    integer(c_int32_t) function un_h5_read_2d_area_attrs(fid, n2d, names, mann, cell_cnt) &
         bind(C, name='un_h5_read_2d_area_attrs')
      import :: c_char, c_int32_t, c_float
      integer(c_int32_t), value :: fid, n2d
      character(kind=c_char), intent(out) :: names(*)
      real(c_float), intent(out) :: mann(*)
      integer(c_int32_t), intent(out) :: cell_cnt(*)
    end function un_h5_read_2d_area_attrs

    integer(c_int32_t) function un_h5_read_bc_lines(fid, nbc, names, sa2d, bctype) &
         bind(C, name='un_h5_read_bc_lines')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, nbc
      character(kind=c_char), intent(out) :: names(*), sa2d(*), bctype(*)
    end function un_h5_read_bc_lines

    integer(c_int32_t) function un_h5_read_ext_faces(fid, nef, bc_id, face_idx) &
         bind(C, name='un_h5_read_ext_faces')
      import :: c_int32_t
      integer(c_int32_t), value :: fid, nef
      integer(c_int32_t), intent(out) :: bc_id(*), face_idx(*)
    end function un_h5_read_ext_faces

    integer(c_int32_t) function un_h5_ensure_group(fid, path, plen) &
         bind(C, name='un_h5_ensure_group')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, plen
      character(kind=c_char), intent(in) :: path(*)
    end function un_h5_ensure_group

    integer(c_int32_t) function un_h5_delete_link(fid, path, plen) &
         bind(C, name='un_h5_delete_link')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, plen
      character(kind=c_char), intent(in) :: path(*)
    end function un_h5_delete_link

    integer(c_int32_t) function un_h5_set_attr_str(fid, obj, olen, attr, alen, val, vlen) &
         bind(C, name='un_h5_set_attr_str')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, olen, alen, vlen
      character(kind=c_char), intent(in) :: obj(*), attr(*), val(*)
    end function un_h5_set_attr_str

    integer(c_int32_t) function un_h5_set_attr_i32(fid, obj, olen, attr, alen, val) &
         bind(C, name='un_h5_set_attr_i32')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, olen, alen, val
      character(kind=c_char), intent(in) :: obj(*), attr(*)
    end function un_h5_set_attr_i32

    integer(c_int32_t) function un_h5_set_attr_f64(fid, obj, olen, attr, alen, val) &
         bind(C, name='un_h5_set_attr_f64')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, olen, alen
      character(kind=c_char), intent(in) :: obj(*), attr(*)
      real(c_double), value :: val
    end function un_h5_set_attr_f64

    integer(c_int32_t) function un_h5_write_f32_1d(fid, path, plen, n, arr) &
         bind(C, name='un_h5_write_f32_1d')
      import :: c_char, c_int32_t, c_float
      integer(c_int32_t), value :: fid, plen, n
      character(kind=c_char), intent(in) :: path(*)
      real(c_float), intent(in) :: arr(*)
    end function un_h5_write_f32_1d

    integer(c_int32_t) function un_h5_write_f64_1d(fid, path, plen, n, arr) &
         bind(C, name='un_h5_write_f64_1d')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, plen, n
      character(kind=c_char), intent(in) :: path(*)
      real(c_double), intent(in) :: arr(*)
    end function un_h5_write_f64_1d

    integer(c_int32_t) function un_h5_write_i32_1d(fid, path, plen, n, arr) &
         bind(C, name='un_h5_write_i32_1d')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, plen, n
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), intent(in) :: arr(*)
    end function un_h5_write_i32_1d

    integer(c_int32_t) function un_h5_write_f32_2d(fid, path, plen, rows, cols, row_maj) &
         bind(C, name='un_h5_write_f32_2d')
      import :: c_char, c_int32_t, c_float
      integer(c_int32_t), value :: fid, plen, rows, cols
      character(kind=c_char), intent(in) :: path(*)
      real(c_float), intent(in) :: row_maj(*)
    end function un_h5_write_f32_2d

    integer(c_int32_t) function un_h5_write_f64_2d(fid, path, plen, rows, cols, row_maj) &
         bind(C, name='un_h5_write_f64_2d')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, plen, rows, cols
      character(kind=c_char), intent(in) :: path(*)
      real(c_double), intent(in) :: row_maj(*)
    end function un_h5_write_f64_2d

    integer(c_int32_t) function un_h5_write_i32_2d(fid, path, plen, rows, cols, row_maj) &
         bind(C, name='un_h5_write_i32_2d')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, plen, rows, cols
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), intent(in) :: row_maj(*)
    end function un_h5_write_i32_2d

    integer(c_int32_t) function un_h5_write_str_1d(fid, path, plen, n, width, packed_ascii) &
         bind(C, name='un_h5_write_str_1d')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, plen, n, width
      character(kind=c_char), intent(in) :: path(*), packed_ascii(*)
    end function un_h5_write_str_1d

    integer(c_int32_t) function un_h5_write_res_xs_attrs(fid, path, plen, nxs, &
         river, reach, rs, name) bind(C, name='un_h5_write_res_xs_attrs')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, plen, nxs
      character(kind=c_char), intent(in) :: path(*), river(*), reach(*), rs(*), name(*)
    end function un_h5_write_res_xs_attrs

    integer(c_int32_t) function un_dss_is_available() bind(C, name='un_dss_is_available')
      import :: c_int32_t
    end function un_dss_is_available

    subroutine un_dss_set_message_level(level) bind(C, name='un_dss_set_message_level')
      import :: c_int32_t
      integer(c_int32_t), value :: level
    end subroutine un_dss_set_message_level

    integer(c_int32_t) function un_h5_enum_pipe_networks(fid, max_nets, names) &
         bind(C, name='un_h5_enum_pipe_networks')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, max_nets
      character(kind=c_char), intent(out) :: names(*)
    end function un_h5_enum_pipe_networks

    integer(c_int32_t) function un_h5_read_pipe_nodes(fid, max_nodes, names, sys_names, &
         node_types, top_inlet, invert_z, base_area, terrain_z, depth) &
         bind(C, name='un_h5_read_pipe_nodes')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, max_nodes
      character(kind=c_char), intent(out) :: names(*), sys_names(*), node_types(*), top_inlet(*)
      real(c_double), intent(out) :: invert_z(*), base_area(*), terrain_z(*), depth(*)
    end function un_h5_read_pipe_nodes

    integer(c_int32_t) function un_h5_read_pipe_conduits(fid, max_cond, names, sys_names, &
         us_node, ds_node, shape, length, rise, span, mann_n, us_el, ds_el, ke_us, kx_ds) &
         bind(C, name='un_h5_read_pipe_conduits')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, max_cond
      character(kind=c_char), intent(out) :: names(*), sys_names(*), us_node(*), ds_node(*), shape(*)
      real(c_double), intent(out) :: length(*), rise(*), span(*), mann_n(*), us_el(*), ds_el(*), ke_us(*), kx_ds(*)
    end function un_h5_read_pipe_conduits

    integer(c_int32_t) function un_h5_read_pipe_inlet_attrs(fid, max_nodes, top_inlet64, &
         side_inlet64, top_inlet_el, side_inlet_el) bind(C, name='un_h5_read_pipe_inlet_attrs')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, max_nodes
      character(kind=c_char), intent(out) :: top_inlet64(*), side_inlet64(*)
      real(c_double), intent(out) :: top_inlet_el(*), side_inlet_el(*)
    end function un_h5_read_pipe_inlet_attrs

    integer(c_int32_t) function un_h5_read_top_inlet_defs(fid, max_defs, names64, &
         orif_area, orif_cd, weir_len, weir_cd, surch_only) bind(C, name='un_h5_read_top_inlet_defs')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, max_defs
      character(kind=c_char), intent(out) :: names64(*)
      real(c_double), intent(out) :: orif_area(*), orif_cd(*), weir_len(*), weir_cd(*)
      integer(c_int32_t), intent(out) :: surch_only(*)
    end function un_h5_read_top_inlet_defs

    integer(c_int32_t) function un_h5_read_side_inlet_defs(fid, max_defs, names64, &
         rise, span, orif_cd, weir_cd, surch_only) bind(C, name='un_h5_read_side_inlet_defs')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, max_defs
      character(kind=c_char), intent(out) :: names64(*)
      real(c_double), intent(out) :: rise(*), span(*), orif_cd(*), weir_cd(*)
      integer(c_int32_t), intent(out) :: surch_only(*)
    end function un_h5_read_side_inlet_defs

    integer(c_int32_t) function un_h5_read_pipe_net_map(fid, net_name, nlen, max_nodes, max_cond, &
         n_node_idx, node_idx, n_cond_idx, cond_idx, n_conn, conn_node_id, conn_area_id, conn_cell_id) &
         bind(C, name='un_h5_read_pipe_net_map')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, nlen, max_nodes, max_cond
      character(kind=c_char), intent(in) :: net_name(*)
      integer(c_int32_t), intent(out) :: n_node_idx, node_idx(*), n_cond_idx, cond_idx(*), &
           n_conn, conn_node_id(*), conn_area_id(*), conn_cell_id(*)
    end function un_h5_read_pipe_net_map

    integer(c_int32_t) function un_h5_read_pipe_conduit_flags(fid, max_cond, us_off, ds_off, flap_gate) &
         bind(C, name='un_h5_read_pipe_conduit_flags')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: fid, max_cond
      real(c_double), intent(out) :: us_off(*), ds_off(*)
      integer(c_int32_t), intent(out) :: flap_gate(*)
    end function un_h5_read_pipe_conduit_flags

    integer(c_int32_t) function un_h5_read_xs_ics_map(fid, nxs, geom_of_ics) &
         bind(C, name='un_h5_read_xs_ics_map')
      import :: c_int32_t
      integer(c_int32_t), value :: fid, nxs
      integer(c_int32_t), intent(out) :: geom_of_ics(*)
    end function un_h5_read_xs_ics_map

    integer(c_int32_t) function un_h5_read_xs_banks(fid, nxs, left_bank, right_bank) &
         bind(C, name='un_h5_read_xs_banks')
      import :: c_int32_t, c_float
      integer(c_int32_t), value :: fid, nxs
      real(c_float), intent(out) :: left_bank(*), right_bank(*)
    end function un_h5_read_xs_banks

    integer(c_int32_t) function un_h5_read_ics2node(fid, nxs, ics2node, has_map) &
         bind(C, name='un_h5_read_ics2node')
      import :: c_int32_t
      integer(c_int32_t), value :: fid, nxs
      integer(c_int32_t), intent(out) :: ics2node(*), has_map
    end function un_h5_read_ics2node

    integer(c_int32_t) function un_h5_read_struct_extra(fid, nst, groupnames, flap_gates, &
         n_gate_grp, lw_span_mult) bind(C, name='un_h5_read_struct_extra')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, nst
      character(kind=c_char), intent(out) :: groupnames(*)
      integer(c_int32_t), intent(out) :: flap_gates(*), n_gate_grp(*), lw_span_mult(*)
    end function un_h5_read_struct_extra

    integer(c_int32_t) function un_h5_read_struct_lw_dist(fid, nst, lw_hw_dist) &
         bind(C, name='un_h5_read_struct_lw_dist')
      import :: c_int32_t, c_float
      integer(c_int32_t), value :: fid, nst
      real(c_float), intent(out) :: lw_hw_dist(*)
    end function un_h5_read_struct_lw_dist

    integer(c_int32_t) function un_h5_read_struct_profiles_full(fid, nst, max_pts, prof_start, &
         prof_cnt, prof_sta, prof_elev, out_npts) bind(C, name='un_h5_read_struct_profiles_full')
      import :: c_int32_t, c_float
      integer(c_int32_t), value :: fid, nst, max_pts
      integer(c_int32_t), intent(out) :: prof_start(*), prof_cnt(*), out_npts
      real(c_float), intent(out) :: prof_sta(*), prof_elev(*)
    end function un_h5_read_struct_profiles_full

    integer(c_int32_t) function un_h5_read_struct_proptab(fid, groupname, glen, max_rows, max_vals, &
         n_curves, info_idx, info_cnt, vals_q, vals_hw, n_vals) bind(C, name='un_h5_read_struct_proptab')
      import :: c_char, c_int32_t, c_float
      integer(c_int32_t), value :: fid, glen, max_rows, max_vals
      character(kind=c_char), intent(in) :: groupname(*)
      integer(c_int32_t), intent(out) :: n_curves, info_idx(*), info_cnt(*), n_vals
      real(c_float), intent(out) :: vals_q(*), vals_hw(*)
    end function un_h5_read_struct_proptab

    integer(c_int32_t) function un_h5_gate_locations(fid, nst, nopen, names, upstream, downstream, &
         structure_id, group_id) bind(C, name='un_h5_gate_locations')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, nst, nopen
      character(kind=c_char), intent(out) :: names(*), upstream(*), downstream(*)
      integer(c_int32_t), intent(out) :: structure_id(*), group_id(*)
    end function un_h5_gate_locations

    integer(c_int32_t) function un_h5_read_gate_groups(fid, max_gg, out_ngg, str_id, names, openings, &
         method, width, height, invert, sluice_cd, radial_cd, orif_cd, weir_cd, open_exp, head_exp, head_reference) &
         bind(C, name='un_h5_read_gate_groups')
      import :: c_char, c_int32_t, c_float
      integer(c_int32_t), value :: fid, max_gg
      integer(c_int32_t), intent(out) :: out_ngg, str_id(*), openings(*), method(*)
      character(kind=c_char), intent(out) :: names(*)
      real(c_float), intent(out) :: width(*), height(*), invert(*), sluice_cd(*), radial_cd(*), &
           orif_cd(*), weir_cd(*), open_exp(*), head_exp(*)
      integer(c_int32_t), intent(out), optional :: head_reference(*)
    end function un_h5_read_gate_groups

    integer(c_int32_t) function un_h5_read_culvert_groups(fid, max_cg, out_ncg, str_id, shape, nbar, &
         rise, span, len, mann, ke, kx, z_us, z_ds) bind(C, name='un_h5_read_culvert_groups')
      import :: c_int32_t, c_float
      integer(c_int32_t), value :: fid, max_cg
      integer(c_int32_t), intent(out) :: out_ncg, str_id(*), shape(*), nbar(*)
      real(c_float), intent(out) :: rise(*), span(*), len(*), mann(*), ke(*), kx(*), z_us(*), z_ds(*)
    end function un_h5_read_culvert_groups

    integer(c_int32_t) function un_h5_read_pipe_pump_stations(fid, max_ps, max_pts, out_nps, &
         inlet_pipe64, outlet_sa64, ws_on, ws_off, curve_start, curve_cnt, &
         out_npts, curve_head, curve_flow) bind(C, name='un_h5_read_pipe_pump_stations')
      import :: c_char, c_int32_t, c_double, c_float
      integer(c_int32_t), value :: fid, max_ps, max_pts
      integer(c_int32_t), intent(out) :: out_nps, curve_start(*), curve_cnt(*), out_npts
      character(kind=c_char), intent(out) :: inlet_pipe64(*), outlet_sa64(*)
      real(c_double), intent(out) :: ws_on(*), ws_off(*)
      real(c_float), intent(out) :: curve_head(*), curve_flow(*)
    end function un_h5_read_pipe_pump_stations

    integer(c_int32_t) function un_h5_read_pipe_pump_extras(fid, max_ps, startup_sec, shutdown_sec, outlet_cell) &
         bind(C, name='un_h5_read_pipe_pump_extras')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: fid, max_ps
      real(c_double), intent(out) :: startup_sec(*), shutdown_sec(*)
      integer(c_int32_t), intent(out) :: outlet_cell(*)
    end function un_h5_read_pipe_pump_extras

    integer(c_int32_t) function un_h5_read_precip_2d(fid, area_name, alen, max_pts, out_npts, t_sec, vals) &
         bind(C, name='un_h5_read_precip_2d')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, alen, max_pts
      character(kind=c_char), intent(in) :: area_name(*)
      integer(c_int32_t), intent(out) :: out_npts
      real(c_double), intent(out) :: t_sec(*), vals(*)
    end function un_h5_read_precip_2d

    integer(c_int32_t) function un_h5_read_flow_faces(fid, area2d, alen, bcline, blen, n, ids, fractions) &
         bind(C, name='un_h5_read_flow_faces')
      import :: c_char, c_int32_t, c_double
      integer(c_int32_t), value :: fid, alen, blen, n
      character(kind=c_char), intent(in) :: area2d(*), bcline(*)
      integer(c_int32_t), intent(out) :: ids(*)
      real(c_double), intent(out) :: fractions(*)
    end function un_h5_read_flow_faces

    integer(c_int32_t) function un_h5_get_2d_flow_tw_check(fid, area2d, alen, bcline, blen) &
         bind(C, name='un_h5_get_2d_flow_tw_check')
      import :: c_char, c_int32_t
      integer(c_int32_t), value :: fid, alen, blen
      character(kind=c_char), intent(in) :: area2d(*), bcline(*)
    end function un_h5_get_2d_flow_tw_check
  end interface

contains

  logical function h5_path_exists(fid, path)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: path
    h5_path_exists = (un_h5_exists(fid, path, int(len_trim(path), c_int32_t)) /= 0)
  end function h5_path_exists

  integer function h5_ensure_grp(fid, path)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: path
    h5_ensure_grp = un_h5_ensure_group(fid, path, int(len_trim(path), c_int32_t))
  end function h5_ensure_grp

  integer function h5_attr_str(fid, obj, attr, val, element)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: obj, attr
    character(len=*), intent(out) :: val
    integer, intent(in), optional :: element
    integer(c_int32_t) :: idx
    idx = 0
    if (present(element)) idx = element - 1
    val = ' '
    h5_attr_str = un_h5_read_attr_str_at(fid, obj, int(len_trim(obj), c_int32_t), &
         attr, int(len_trim(attr), c_int32_t), val, int(len(val), c_int32_t), idx)
  end function h5_attr_str

  integer function h5_attr_i32(fid, obj, attr, val)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: obj, attr
    integer(c_int32_t), intent(out) :: val
    h5_attr_i32 = un_h5_read_attr_i32(fid, obj, int(len_trim(obj), c_int32_t), &
         attr, int(len_trim(attr), c_int32_t), val)
  end function h5_attr_i32

  integer function h5_attr_f64(fid, obj, attr, val, element)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: obj, attr
    real(c_double), intent(out) :: val
    integer, intent(in), optional :: element
    integer(c_int32_t) :: idx
    idx = 0
    if (present(element)) idx = element - 1
    val = 0.0_c_double
    h5_attr_f64 = un_h5_read_attr_f64_at(fid, obj, int(len_trim(obj), c_int32_t), &
         attr, int(len_trim(attr), c_int32_t), val, idx)
  end function h5_attr_f64

  integer function h5_set_str(fid, obj, attr, val)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: obj, attr, val
    h5_set_str = un_h5_set_attr_str(fid, obj, int(len_trim(obj), c_int32_t), &
         attr, int(len_trim(attr), c_int32_t), val, int(len_trim(val), c_int32_t))
  end function h5_set_str

  integer function h5_set_i32(fid, obj, attr, val)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: obj, attr
    integer(c_int32_t), intent(in) :: val
    h5_set_i32 = un_h5_set_attr_i32(fid, obj, int(len_trim(obj), c_int32_t), &
         attr, int(len_trim(attr), c_int32_t), val)
  end function h5_set_i32

  integer function h5_set_f64(fid, obj, attr, val)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: obj, attr
    real(c_double), intent(in) :: val
    h5_set_f64 = un_h5_set_attr_f64(fid, obj, int(len_trim(obj), c_int32_t), &
         attr, int(len_trim(attr), c_int32_t), val)
  end function h5_set_f64

  integer function h5_dims(fid, ds, ndims, d0, d1)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: ds
    integer(c_int32_t), intent(out) :: ndims, d0, d1
    h5_dims = un_h5_ds_dims(fid, ds, int(len_trim(ds), c_int32_t), ndims, d0, d1)
  end function h5_dims

  integer function h5_delete_lnk(fid, path)
    integer(c_int32_t), intent(in) :: fid
    character(len=*), intent(in) :: path
    h5_delete_lnk = un_h5_delete_link(fid, path, int(len_trim(path), c_int32_t))
  end function h5_delete_lnk

  integer function h5_read_i32(fid, ds, buf, max_n)
    integer(c_int32_t), intent(in) :: fid, max_n
    character(len=*), intent(in) :: ds
    integer(c_int32_t), intent(out) :: buf(*)
    h5_read_i32 = un_h5_read_i32(fid, ds, int(len_trim(ds), c_int32_t), buf, max_n)
  end function h5_read_i32

  integer function h5_read_f32(fid, ds, buf, max_n)
    integer(c_int32_t), intent(in) :: fid, max_n
    character(len=*), intent(in) :: ds
    real(c_float), intent(out) :: buf(*)
    h5_read_f32 = un_h5_read_f32(fid, ds, int(len_trim(ds), c_int32_t), buf, max_n)
  end function h5_read_f32

  integer function h5_read_f64(fid, ds, buf, max_n)
    integer(c_int32_t), intent(in) :: fid, max_n
    character(len=*), intent(in) :: ds
    real(c_double), intent(out) :: buf(*)
    h5_read_f64 = un_h5_read_f64(fid, ds, int(len_trim(ds), c_int32_t), buf, max_n)
  end function h5_read_f64

  integer function h5_write_f32_1d(fid, path, n, arr)
    integer(c_int32_t), intent(in) :: fid, n
    character(len=*), intent(in) :: path
    real(c_float), intent(in) :: arr(*)
    h5_write_f32_1d = un_h5_write_f32_1d(fid, path, int(len_trim(path), c_int32_t), n, arr)
  end function h5_write_f32_1d

  integer function h5_write_f64_1d(fid, path, n, arr)
    integer(c_int32_t), intent(in) :: fid, n
    character(len=*), intent(in) :: path
    real(c_double), intent(in) :: arr(*)
    h5_write_f64_1d = un_h5_write_f64_1d(fid, path, int(len_trim(path), c_int32_t), n, arr)
  end function h5_write_f64_1d

  integer function h5_write_i32_1d(fid, path, n, arr)
    integer(c_int32_t), intent(in) :: fid, n
    character(len=*), intent(in) :: path
    integer(c_int32_t), intent(in) :: arr(*)
    h5_write_i32_1d = un_h5_write_i32_1d(fid, path, int(len_trim(path), c_int32_t), n, arr)
  end function h5_write_i32_1d

  integer function h5_write_f32_2d(fid, path, rows, cols, row_maj)
    integer(c_int32_t), intent(in) :: fid, rows, cols
    character(len=*), intent(in) :: path
    real(c_float), intent(in) :: row_maj(*)
    h5_write_f32_2d = un_h5_write_f32_2d(fid, path, int(len_trim(path), c_int32_t), rows, cols, row_maj)
  end function h5_write_f32_2d

  integer function h5_write_f64_2d(fid, path, rows, cols, row_maj)
    integer(c_int32_t), intent(in) :: fid, rows, cols
    character(len=*), intent(in) :: path
    real(c_double), intent(in) :: row_maj(*)
    h5_write_f64_2d = un_h5_write_f64_2d(fid, path, int(len_trim(path), c_int32_t), rows, cols, row_maj)
  end function h5_write_f64_2d

  integer function h5_write_i32_2d(fid, path, rows, cols, row_maj)
    integer(c_int32_t), intent(in) :: fid, rows, cols
    character(len=*), intent(in) :: path
    integer(c_int32_t), intent(in) :: row_maj(*)
    h5_write_i32_2d = un_h5_write_i32_2d(fid, path, int(len_trim(path), c_int32_t), rows, cols, row_maj)
  end function h5_write_i32_2d

  integer function h5_write_str_1d(fid, path, n, width, packed_ascii)
    integer(c_int32_t), intent(in) :: fid, n, width
    character(len=*), intent(in) :: path
    character(kind=c_char), intent(in) :: packed_ascii(*)
    h5_write_str_1d = un_h5_write_str_1d(fid, path, int(len_trim(path), c_int32_t), n, width, packed_ascii)
  end function h5_write_str_1d

  integer function h5_write_res_xs_attrs(fid, path, nxs, river, reach, rs, name)
    integer(c_int32_t), intent(in) :: fid, nxs
    character(len=*), intent(in) :: path
    character(kind=c_char), intent(in) :: river(*), reach(*), rs(*), name(*)
    h5_write_res_xs_attrs = un_h5_write_res_xs_attrs(fid, path, int(len_trim(path), c_int32_t), nxs, river, reach, rs, name)
  end function h5_write_res_xs_attrs

end module unsteady_hdf5_mod
