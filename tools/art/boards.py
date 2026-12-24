"""The boards: general sizes, our own colors. Lengths are millimeters; tail at -x, nose at +x, y >= 0 is one half."""

SHORT = dict(  # A short cruiser with a kicktail.
    length=750, width=268, thick=11.5, spine=(-275, 270), kick=(-290, -375, 32), nose=(300, 375, 6), camber=0, concave=8,
    widths=[(-375, 104), (-280, 113), (-120, 127), (80, 134), (210, 131), (320, 119), (375, 110)], ends=(105, 130),
    axles=(-226, 252), track=136, tail_bumper=True,
    cases=[dict(x=(-122, 238), y=(80, 78), high=35, control=(-122, -2), battery=(-2, 238))])

LONG = dict(  # A long board whose ends taper between the wheels.
    length=965, width=280, thick=13, spine=(-432, 432), kick=(-400, -482, 5), nose=(400, 482, 5), camber=13, concave=7,
    widths=[(-482, 60), (-425, 62), (-370, 76), (-300, 108), (-205, 133), (-100, 139.5), (0, 140), (100, 139.5), (205, 134), (305, 109), (380, 75), (430, 60), (482, 57)],
    ends=(62, 66), axles=(-384, 384), track=133, tail_bumper=False,
    cases=[dict(x=(-284, -146), y=(68, 84), high=33, control=(-284, -146)), dict(x=(70, 338), y=(97, 70), high=37, battery=(70, 338))])


def board(shape, **more):
    return {**shape, 'wheel': 80, 'hub': '#C9CBCE', 'bushing': '#8E9196', 'metal': False, 'accent': '#5B5F64', **more}


BOARDS = {
    'mini-s': board(SHORT, grip='#4C4B4A', under='maple', cut=[('across', 118, 5), ('across', 130, 2.2)], cut_color='#D8C3A0',
                    ply=['#D9C39C', '#8E7B60', '#D9C39C'], tire='#B9AE9B', hub='#3A3B3D', stripe='#3D4146', accent='#5C554A',
                    stripes=[('along', 99, 9), ('along', 88, 3), ('along', -99, 9), ('along', -88, 3)]),
    'mini-x': board(SHORT, grip='#333436', under='graphite', cut=[('along', 0, 4)], cut_color='#A9ACB0',
                    ply=['#5C5F63', '#9A9DA1', '#5C5F63'], tire='#85888C', hub='#DADCDE', stripe='#A4A7AB', accent='#4A4C50',
                    stripes=[('along', 103, 3), ('along', 95, 3), ('along', -103, 3), ('along', -95, 3)], case_extra=7),
    'dual-plus': board(LONG, grip='#4A4642', under='bamboo', cut=[('along', 42, 9), ('along', 31, 3)], cut_color='#CF9C5C',
                       ply=['#DDB276', '#8A5B2E', '#DDB276'], tire='#D9CFBC', hub='#4B4038', stripe='#4A2F1C', accent='#7A5230',
                       stripes=[('along', 42, 14), ('along', 27, 4)]),
    'plus': board(LONG, grip='#45484C', under='slate', cut=[('across', 205, 9), ('across', 189, 3)], cut_color='#8FA6BA',
                  ply=['#D6C6A6', '#4C5E70', '#D6C6A6'], tire='#8D9196', hub='#D4D7DA', stripe='#D9DEE2', accent='#4F6375', wheel=85,
                  stripes=[('along', -34, 14), ('along', -18, 4)]),
    'stealth': board(LONG, grip='#2B2C2F', under='black', cut=[('along', 6, 5), ('along', -6, 5)], cut_color='#0C0C0D',
                     ply=['#4A4C50', '#85888E', '#4A4C50'], tire='#3A3C40', hub='#8B8E94', stripe='#050506', wheel=85,
                     stripes=[('along', 8, 9), ('along', -8, 9)]),
    'camo': board(SHORT, grip='#303134', under='camo', cut=[], cut_color='#101112', ply=['#141415', '#2A2A2C', '#141415'], ply_core='#FF6A0A',
                  tire='#8A8C90', hub='#A39C8E', stripe='#000000', stripes=[], wheel=105, wide=56, metal=True, bushing='#7A6A96'),
}
