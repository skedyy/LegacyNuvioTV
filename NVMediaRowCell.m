#import "NVMediaRowCell.h"
#import "NVTheme.h"
#import <QuartzCore/QuartzCore.h>

@interface NVMediaRowCell ()
@property (nonatomic, strong) UIView *barBack;
@property (nonatomic, strong) UIView *barFill;
@end

@implementation NVMediaRowCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid])) {
        self.backgroundColor = [NVTheme card];
        UIView *sel = [[UIView alloc] init];
        sel.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
        self.selectedBackgroundView = sel;
        _thumbWidth = 100;

        _thumb = [[UIImageView alloc] init];
        _thumb.backgroundColor = [NVTheme background];
        _thumb.contentMode = UIViewContentModeScaleAspectFill;
        _thumb.clipsToBounds = YES;
        _thumb.layer.cornerRadius = 5;
        [self.contentView addSubview:_thumb];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.numberOfLines = 2;
        _titleLabel.font = [UIFont boldSystemFontOfSize:16];
        _titleLabel.textColor = [UIColor whiteColor];
        [self.contentView addSubview:_titleLabel];

        _subLabel = [[UILabel alloc] init];
        _subLabel.font = [UIFont systemFontOfSize:13];
        _subLabel.textColor = [NVTheme secondaryText];
        [self.contentView addSubview:_subLabel];

        _barBack = [[UIView alloc] init];
        _barBack.backgroundColor = [UIColor colorWithWhite:1 alpha:0.15];
        _barBack.hidden = YES;
        [self.contentView addSubview:_barBack];

        _barFill = [[UIView alloc] init];
        _barFill.backgroundColor = [NVTheme accent];
        [_barBack addSubview:_barFill];
    }
    return self;
}

- (void)setProgress:(double)p {
    _progress = p;
    [self setNeedsLayout];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.thumb.image = nil;
    self.imageKey = nil;
    self.progress = 0;
    self.titleLabel.text = nil;
    self.subLabel.text = nil;
    self.subLabel.textColor = [NVTheme secondaryText];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    self.thumb.frame = CGRectMake(16, 8, self.thumbWidth, h - 16);
    CGFloat x = 16 + self.thumbWidth + 12, tw = w - x - 16;

    CGSize ts = [self.titleLabel sizeThatFits:CGSizeMake(tw, CGFLOAT_MAX)];
    CGFloat th = MIN(ts.height, 40);
    self.titleLabel.frame = CGRectMake(x, 10, tw, th);
    self.subLabel.frame = CGRectMake(x, 10 + th + 4, tw, 18);

    self.barBack.frame = CGRectMake(x, h - 14, tw, 3);
    self.barFill.frame = CGRectMake(0, 0, tw * MAX(0, MIN(1, self.progress)), 3);
    self.barBack.hidden = (self.progress <= 0);
}

@end
