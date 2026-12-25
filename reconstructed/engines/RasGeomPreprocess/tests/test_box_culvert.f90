program rectangular_culvert
  use geom_2d_pipe_struct_mod, only: box_flow, approach_head
  implicit none
  real(8), parameter :: g=32.174d0, m=.3048d0, kn=m**(-1.d0/3.d0)
  real(8), parameter :: d=4.d0,b=6.d0,l=30.d0,full=b*d,area_r=full/(2.d0*(b+d))
  real(8) :: v,w,q,qs,h,t,res,prev,hc
  integer :: i,s,n,fail
  n=0
  fail=0
  call check('dry',solve(0.d0,0.d0),0.d0)
  call check('balanced',solve(6.d0,6.d0),0.d0)
  call check('reverse head',solve(5.d0,6.d0),0.d0)
  call check('no barrel',box_flow(1,d,0.d0,l,.013d0,.4d0,1.d0,0.d0,2.d0,0.d0,g,kn),0.d0)
  res=1.4d0+2.d0*g*l*(.013d0/kn)**2/area_r**(4.d0/3.d0)
  do i=1,15
    t=6.d0
    h=t+i*.05d0
    call check('pressure outlet',solve(h,t),full*sqrt(2.d0*g*(h-t)/res))
  end do
  call check('velocity head',approach_head(2,[0.d0,b],[0.d0,0.d0],d,full,g),.5d0/g)
  call check('sloping bank',approach_head(2,[0.d0,8.d0],[0.d0,8.d0],4.d0,8.d0,g),.5d0/g)
  call check('dry approach',approach_head(2,[0.d0,b],[5.d0,5.d0],d,1.d0,g),0.d0)
  call check('critical limit',approach_head(2,[0.d0,b],[0.d0,0.d0],d,5000.d0,g),.5d0*d)
  ! A frictionless outlet with zero entry loss leaves inlet control active.
  do s=1,3
    do i=1,3
      q=i*full*sqrt(d)
      hc=1.5d0*((q/b)**2/g)**(1.d0/3.d0)
      h=hc+merge(.026d0*i,.061d0*i**.75d0,s==1)*d
      call check('inlet below transition',box_flow(s,d,b,l,0.d0,0.d0,1.d0,0.d0,h,0.d0,g,kn),q)
    end do
    q=5.d0*full*sqrt(d)
    select case (s)
    case (1)
      h=d*(.0347d0*25.d0+.81d0)
    case (2)
      h=d*(.0400d0*25.d0+.80d0)
    case (3)
      h=d*(.0423d0*25.d0+.82d0)
    end select
    call check('submerged inlet',box_flow(s,d,b,l,0.d0,0.d0,1.d0,0.d0,h,0.d0,g,kn),q)
  end do
  do i=1,24
    h=.5d0*i
    t=.75d0*h
    q=solve(h,t)
    qs=box_flow(1,d*m,b*m,l*m,.013d0,.4d0,1.d0,0.d0,h*m,t*m,g*m,1.d0)
    call check('dimensional equivalence',q*m**3,qs)
  end do
  do s=0,3
    prev=0.d0
    do i=1,120
      v=solve(.1d0*i,2.d0*s)
      call ordered('rising head',v,prev)
      prev=v
    end do
  end do
  do s=1,6
    prev=huge(1.d0)
    do i=0,120
      w=solve(2.d0*s,.1d0*i)
      call ordered('rising tailwater',prev,w)
      prev=w
    end do
  end do
  print *, 'tested',n,'failed',fail
  if (fail>0) error stop 1
contains
  real(8) function solve(head,tail)
    real(8),intent(in) :: head,tail
    solve=box_flow(1,d,b,l,.013d0,.4d0,1.d0,0.d0,head,tail,g,kn)
  end function
  subroutine check(title,val,exact)
    character(*),intent(in) :: title
    real(8),intent(in) :: val,exact
    n=n+1
    if (.not.(abs(val-exact)<=1.d-5*max(1.d0,abs(exact)))) then
      print *,title,val,exact
      fail=fail+1
    end if
  end subroutine
  subroutine ordered(title,larger,smaller)
    character(*),intent(in) :: title
    real(8),intent(in) :: larger,smaller
    n=n+1
    if (.not.(larger>=smaller.and.smaller>=0.d0)) then
      print *,title,larger,smaller
      fail=fail+1
    end if
  end subroutine
end program
