// Developed by Aadhar Agarwal
// Copies the 3D configuration fields from the source quote line onto the order product.

trigger OrderItemConfiguration on OrderItem(before insert, before update) {
  ConfigurationSnapshotService.applyQuoteLineConfiguration(Trigger.new);
}
