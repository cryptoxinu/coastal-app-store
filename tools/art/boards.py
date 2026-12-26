"""The boards: general sizes, our own colors. Lengths are millimeters; tail at -x, nose at +x, y >= 0 is one half."""

SHORT = dict(  # A short cruiser with a kicktail.
    length=750, width=268, thick=11.5, spine=(-275, 270), kick=(-290, -375, 32), nose=(300, 375, 6), camber=0, concave=8,
    widths=[(-375, 104), (-280, 113), (-120, 127), (80, 134), (210, 131), (320, 119), (375, 110)], ends=(105, 130),
    axles=(-226, 252), track=136, tail_bumper=True,
    cases=[dict(x=(-122, 238), y=(80, 78), high=35, control=(-122, -2), battery=(-2, 238))])

MINI = {**SHORT, 'widths': [(-375, 101), (-290, 113), (-150, 128), (0, 134), (120, 134), (240, 125), (330, 112), (375, 104)], 'ends': (72, 112),
        'groove': dict(length=634, shift=8, ends=(78, 104), widths=[(-317, 76), (-250, 86), (-130, 102), (0, 109), (120, 109), (230, 99), (317, 84)])}

LONG = dict(  # A long board: straight sides, then quick hips down to narrow ends between the wheels.
    length=965, width=280, thick=13, spine=(-432, 432), kick=(-400, -482, 5), nose=(400, 482, 5), camber=13, concave=7,
    widths=[(-482, 58), (-425, 61), (-385, 66), (-330, 87), (-285, 113), (-235, 132), (-170, 139), (0, 140), (150, 140), (205, 135), (260, 114), (310, 87), (355, 67), (410, 58), (482, 56)],
    ends=(62, 66), axles=(-384, 384), track=133, tail_bumper=False,
    cases=[dict(x=(-284, -146), y=(68, 84), high=33, control=(-284, -146)), dict(x=(58, 322), y=(97, 72), high=37, battery=(58, 322))])


def board(shape, **more):
    return {**shape, 'wheel': 80, 'hub': '#C9CBCE', 'bushing': '#8E9196', 'metal': False, 'accent': '#5B5F64', 'cut': [], 'stripes': [], **more}


def stock(shape, **more):
    """A board as it was sold: black grip with a lighter nose, dark parts, an orange button and solid wheel cores. No maker's marks."""
    return board(shape, **{'stock': True, 'cut_color': '#0B0B0C', 'button': '#FF6A0A', 'stripe': '#1B1C1E', 'bushing': '#2B2C2F', **more})


BLACK_EDGE = ['#232427', '#303135', '#232427']
WOOD_EDGE = ['#1E1F21', '#A98253', '#DDBF95']

# panel: where the lighter grip starts, how far it leans, and how much lighter it is.
# block: the same for the paint underneath, as (start, lean, side it covers, color or wood).
BOARDS = {
    'mini-s': stock(MINI, grip='#37383C', panel=(118, .22, 1.7), under='black', block=(-262, 0, -1, 'maple'), ply=BLACK_EDGE,
                    tire='#FF6A0A', hub='#ECE7DF', accent='#F6EFE6'),
    'mini-x': stock(MINI, grip='#37383C', panel=(118, .22, 1.7), under='black', block=(-262, 0, -1, 'maple'), ply=BLACK_EDGE,
                    tire='#7B7D82', hub='#E6E7E9', accent='#F1F2F3', case_extra=7),
    'dual-plus': stock(LONG, grip='#393B40', panel=(-150, -.9, 1.3), under='bamboo', ply=WOOD_EDGE, tire='#FF5512', hub='#E2490E', accent='#FF5512'),
    'plus': stock(LONG, grip='#323337', panel=(142, .22, 1.8), under='bamboo', block=(20, -.45, 1, '#59626D'), ply=WOOD_EDGE,
                  tire='#FF6208', hub='#EDE3DB', accent='#F7EDE5', wheel=85),
    'stealth': stock(LONG, grip='#303134', panel=(142, .22, 1.8), under='black', block=(20, -.45, 1, '#4A515A'), ply=WOOD_EDGE,
                     tire='#1F2022', hub='#9A9CA0', accent='#6D6F73', wheel=85),
    'camo': board(SHORT, grip='#303134', under='camo', cut=[], cut_color='#101112', ply=['#141415', '#2A2A2C', '#141415'], ply_core='#FF6A0A',
                  tire='#8A8C90', hub='#A39C8E', stripe='#000000', stripes=[], wheel=105, wide=56, metal=True, bushing='#7A6A96'),
}
