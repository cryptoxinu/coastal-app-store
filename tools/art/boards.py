"""The boards: general sizes, our own colors. Lengths are millimeters; tail at -x, nose at +x, y >= 0 is one half."""

SHORT = dict(  # A short cruiser with a kicktail.
    length=750, width=286, thick=11.5, spine=(-285, 270), kick=(-292, -375, 34), nose=(300, 375, 7), camber=0, concave=8,
    half=[(-375, 0), (-373, 48), (-360, 82), (-332, 104), (-255, 122), (-110, 136), (50, 143), (185, 141), (272, 129),
          (330, 106), (362, 72), (374, 34), (375, 0)],
    axles=(-228, 252), tail_bumper=True,
    cases=[dict(kind='control', x=(-124, 4), y=(80, 88), high=36), dict(kind='battery', x=(9, 238), y=(90, 74), high=34)])

LONG = dict(  # A long board whose ends taper between the wheels.
    length=965, width=280, thick=13, spine=(-440, 440), kick=(-400, -482, 5), nose=(400, 482, 5), camber=13, concave=7,
    half=[(-482, 0), (-479, 30), (-466, 50), (-440, 61), (-400, 67), (-358, 79), (-312, 104), (-255, 127), (-175, 138),
          (0, 140), (175, 138), (268, 127), (328, 104), (372, 78), (412, 64), (446, 56), (470, 42), (480, 24), (482, 0)],
    axles=(-384, 384), tail_bumper=False,
    cases=[dict(kind='control', x=(-286, -150), y=(66, 86), high=33), dict(kind='battery', x=(62, 338), y=(100, 66), high=37)])


def board(shape, **more):
    return {**shape, 'wheel': 80, 'hub': '#C9CBCE', 'bushing': '#8E9196', 'metal': False, **more}


BOARDS = {
    'mini-s': board(SHORT, grip='#4C4B4A', under='maple', cut=[('across', 118, 5), ('across', 130, 2.2)], cut_color='#D8C3A0',
                    ply=['#D9C39C', '#8E7B60', '#D9C39C'], tire='#B9AE9B', hub='#3A3B3D', stripe='#3D4146',
                    stripes=[('along', 104, 9), ('along', 92, 3), ('along', -104, 9), ('along', -92, 3)]),
    'mini-x': board(SHORT, grip='#38393B', under='pine', cut=[('along', 0, 4)], cut_color='#6F9A84',
                    ply=['#1E2A26', '#56786A', '#1E2A26'], tire='#3E4144', hub='#A9B3AE', stripe='#B9C9BE',
                    stripes=[('along', 106, 3), ('along', 98, 3), ('along', -106, 3), ('along', -98, 3)], case_extra=7),
    'dual-plus': board(LONG, grip='#4A4642', under='bamboo', cut=[('along', 34, 9), ('along', 22, 3)], cut_color='#CF9C5C',
                       ply=['#DDB276', '#8A5B2E', '#DDB276'], tire='#D9CFBC', hub='#4B4038', stripe='#4A2F1C',
                       stripes=[('along', 34, 14), ('along', 18, 4)]),
    'plus': board(LONG, grip='#45484C', under='slate', cut=[('across', 205, 9), ('across', 189, 3)], cut_color='#8FA6BA',
                  ply=['#D6C6A6', '#4C5E70', '#D6C6A6'], tire='#8D9196', hub='#D4D7DA', stripe='#D9DEE2', wheel=85,
                  stripes=[('along', -34, 14), ('along', -18, 4)]),
    'stealth': board(LONG, grip='#2E2F31', under='black', cut=[('along', 6, 5), ('along', -6, 5)], cut_color='#0C0C0D',
                     ply=['#1A1A1B', '#3A3A3C', '#1A1A1B'], tire='#26272A', hub='#4A4C50', stripe='#050506', wheel=85,
                     stripes=[('along', 8, 9), ('along', -8, 9)]),
    'camo': board(SHORT, grip='#333437', under='camo', cut=[], cut_color='#101112', ply=['#141415', '#2A2A2C', '#141415'],
                  tire='#FFFFFF', hub='#8C867A', stripe='#000000', stripes=[], wheel=105, metal=True, bushing='#6C5B8C'),
}
