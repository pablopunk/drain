// A form in a sheet that comes up half way, with a grabber.
#import "Chrome.h"

@interface DrainForm : UITableViewController <UITextFieldDelegate>
@property(nonatomic) NSArray<UITextField *> *fields;
@property(nonatomic, copy) void (^done)(NSArray<NSString *> *);
@end

@implementation DrainForm
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.fields.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)at {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UITextField *field = self.fields[at.row];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:field];
    UILayoutGuide *in = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:in.leadingAnchor],
        [field.trailingAnchor constraintEqualToAnchor:in.trailingAnchor],
        [field.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
        [field.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
        [field.heightAnchor constraintGreaterThanOrEqualToConstant:44],
    ]];
    return cell;
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.fields.firstObject becomeFirstResponder];
}
- (void)save {
    NSMutableArray *texts = [NSMutableArray array];
    for (UITextField *field in self.fields) [texts addObject:field.text ?: @""];
    self.done(texts);
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

void DrainPrompt(NSDictionary *ask, UIViewController *from, void (^done)(NSArray<NSString *> *)) {
    DrainForm *form = [[DrainForm alloc] initWithStyle:UITableViewStyleInsetGrouped];
    form.done = done;
    form.title = ask[@"title"];
    NSArray<NSString *> *names = ask[@"names"], *values = ask[@"values"];
    NSMutableArray *fields = [NSMutableArray array];
    [names enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
        UITextField *field = [UITextField new];
        field.placeholder = name;
        field.text = i < values.count ? values[i] : @"";
        field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        field.adjustsFontForContentSizeCategory = YES;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        [fields addObject:field];
    }];
    form.fields = fields;
    __weak DrainForm *weak = form;
    form.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
        target:nil action:nil];
    form.navigationItem.leftBarButtonItem.primaryAction = [UIAction actionWithTitle:@"Cancel" image:nil identifier:nil
        handler:^(UIAction *a) { [weak dismissViewControllerAnimated:YES completion:nil]; }];
    form.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:
        [UIAction actionWithTitle:@"Save" image:nil identifier:nil handler:^(UIAction *a) { [weak save]; }]];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:form];
    nav.view.tintColor = DrainAccent();
    UISheetPresentationController *sheet = nav.sheetPresentationController;
    sheet.detents = @[ UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent ];
    sheet.prefersGrabberVisible = YES;
    [from presentViewController:nav animated:YES completion:nil];
}
